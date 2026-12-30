import AppKit
import SwiftUI
import UniBarCore

/// Files dropped on a folder of the bar go into it, as in the Dock. Nothing is ever replaced or deleted, and Undo brings everything back.
@MainActor enum FolderMover {
    struct Work: Sendable {
        var done: [FolderTransfer] = []
        var trouble: (file: String, reason: String)?
        var copies = false
    }

    /// Apps are not moved: dropping one keeps it in the bar, as before.
    static func target(_ folder: URL, name: String) -> DropTarget {
        DropTarget(takes: { !movable($0, folder).isEmpty }, copies: { crosses(movable($0, folder), folder) },
                   hint: { copies in "\(copies ? "Copy" : "Move") to \(name)" },
                   drop: { files, copies, anchor in take(files, into: folder, name: name, copies: copies, from: anchor) })
    }

    /// The place a file really has. A folder on the way can be a link, but a link that is dropped is moved itself.
    private nonisolated static func real(_ file: URL) -> URL {
        file.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().appending(path: file.lastPathComponent)
    }
    private nonisolated static func path(_ url: URL) -> String {
        let path = url.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }
    private nonisolated static func movable(_ files: [URL], _ folder: URL) -> [URL] {
        let files = files.filter { $0.pathExtension != "app" }.map(real), kept = Set(FolderDrop.movable(files.map(path), into: path(folder.resolvingSymlinksInPath())))
        return files.filter { kept.contains(path($0)) }
    }

    /// Between two disks Finder copies, and so does UniBar.
    private nonisolated static func crosses(_ files: [URL], _ folder: URL) -> Bool {
        func disk(_ url: URL) -> (any NSObjectProtocol)? { (try? url.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier }
        guard let there = disk(folder.resolvingSymlinksInPath()) else { return false }
        return files.contains { file in disk(file).map { !$0.isEqual(there) } ?? false }
    }

    private static func take(_ files: [URL], into folder: URL, name: String, copies: Bool, from anchor: Anchor) {
        let spot = FixedAnchor(frame: anchor.frame, like: anchor)
        let busyID = "folder-busy-\(UUID())"
        let busy = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            PopoverCenter.shared.show(busyID, from: spot) {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("\(copies ? "Copying" : "Moving") to \(name)…").lineLimit(1) }
                    .padding(.horizontal, Metrics.rowSide).frame(minHeight: Metrics.rowHeight)
            }
        }
        Task {
            let work = await move(files, into: folder, copies: copies)
            busy.cancel()
            if PopoverCenter.shared.openID == busyID { PopoverCenter.shared.close() }
            guard let first = work.done.first else {
                if let trouble = work.trouble {
                    MenuPresenter.tell("Nothing went to \(name)", trouble.reason, button: "Open in Finder") { NSWorkspace.shared.open(folder) }
                }
                return
            }
            // What did move can always go back, also when a part of it stayed.
            let what = work.done.count == 1 ? "“\(first.to.lastPathComponent)”" : "\(work.done.count) items", stayed = work.trouble.map { ", “\($0.file)” was not" } ?? ""
            UndoNote.show("\(what) \(work.copies ? "copied" : "moved") to \(name)\(stayed)", from: spot) { undo(work, name, spot) }
        }
    }

    @concurrent nonisolated static func move(_ files: [URL], into folder: URL, copies: Bool) async -> Work {
        let folder = folder.resolvingSymlinksInPath(), disk = FileManager.default
        var work = Work(copies: copies || crosses(files, folder))
        for file in movable(files, folder) {
            let name = FolderDrop.name(file.lastPathComponent) { (try? disk.attributesOfItem(atPath: path(folder.appending(path: $0)))) != nil }
            let place = folder.appending(path: name, directoryHint: .notDirectory)
            do {
                work.done.append(try FolderTransfer.perform(from: file, to: place, copy: work.copies))
            } catch {
                work.trouble = (file.lastPathComponent, error.localizedDescription)
            }
        }
        return work
    }

    /// Copies go to the Trash. Moved files go back, unless something else has taken their place.
    private static func undo(_ work: Work, _ name: String, _ spot: Anchor) {
        Task {
            let (left, recovered) = await back(work.done)
            guard left > 0 else { return }
            let message = "Couldn’t undo \(left == 1 ? "1 item" : "\(left) items") in \(name)"
            if recovered.isEmpty { UndoNote.tell(message, from: spot); return }
            MenuPresenter.tell(message, "Some items couldn’t go back to their previous locations. They were kept separately.", button: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(recovered)
            }
        }
    }
    @concurrent nonisolated static func back(_ done: [FolderTransfer]) async -> (Int, [URL]) {
        var left = 0, recovered: [URL] = []
        for transfer in done {
            switch transfer.undoResult() {
            case .restored: continue
            case .failed: break
            case .recovered(let location): recovered.append(location)
            }
            left += 1
        }
        return (left, recovered)
    }
}
