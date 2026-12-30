import Darwin
import Foundation

/// A receipt for Undo. Take the identity before publishing the name in the destination folder.
public struct FolderTransfer: Sendable {
    public let from: URL
    public let to: URL
    private let copied: Bool
    private let identity: Identity

    /// lstat describes the link itself, including when its target is missing.
    private struct Identity: Equatable, Sendable {
        let volume: dev_t
        let inode: ino_t
        let generation: UInt32
        let birthSeconds: Int
        let birthNanoseconds: Int

        init(_ url: URL) throws {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            volume = info.st_dev
            inode = info.st_ino
            generation = info.st_gen
            birthSeconds = info.st_birthtimespec.tv_sec
            birthNanoseconds = info.st_birthtimespec.tv_nsec
        }
    }

    /// The public name can become occupied after the free-name check. Never overwrite it.
    private static func publish(_ source: URL, at destination: URL) throws {
        guard renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private static func stagingDirectory(beside url: URL) throws -> URL {
        let directory = url.deletingLastPathComponent().appending(path: ".unibar-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return directory
    }

    public static func perform(from: URL, to: URL, copy: Bool) throws -> Self {
        try perform(from: from, to: to, copy: copy, copyItem: FileManager.default.copyItem)
    }

    static func perform(from: URL, to: URL, copy: Bool, copyItem: (URL, URL) throws -> Void) throws -> Self {
        guard copy else {
            let item = try Identity(from)
            try publish(from, at: to)
            return Self(from: from, to: to, copied: false, identity: item)
        }
        // Only a private staging directory can contain a partial copy. Never clean up the public path.
        let staging = try stagingDirectory(beside: to)
        let disk = FileManager.default
        let directory = try Identity(staging)
        defer { if (try? Identity(staging)) == directory { try? disk.removeItem(at: staging) } }
        let draft = staging.appending(path: to.lastPathComponent, directoryHint: .notDirectory)
        try copyItem(from, draft)
        let item = try Identity(draft)
        try publish(draft, at: to)
        return Self(from: from, to: to, copied: true, identity: item)
    }

    public enum UndoResult: Equatable, Sendable {
        case restored, failed
        /// The public name was occupied during rollback. Show the user where the item was kept.
        case recovered(URL)
    }

    public func undo() -> Bool { undoResult() == .restored }

    public func undoResult() -> UndoResult {
        undoResult { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }

    func undo(trash: (URL) throws -> Void) -> Bool { undoResult(trash: trash) == .restored }

    func undoResult(beforeClaim: () throws -> Void = {}, trash: (URL) throws -> Void) -> UndoResult {
        var result = UndoResult.failed
        var error: NSError?
        NSFileCoordinator().coordinate(writingItemAt: to, options: copied ? .forDeleting : .forMoving, error: &error) { url in
            guard url.path == to.path, (try? Identity(url)) == identity,
                  let directory = try? Self.stagingDirectory(beside: url) else { return }
            // Only remove an empty directory. A failed rollback must never delete the item inside.
            defer { _ = rmdir(directory.path) }
            let staged = directory.appending(path: url.lastPathComponent, directoryHint: .notDirectory)
            do {
                try beforeClaim()
                try Self.publish(url, at: staged)
            } catch { return }
            // A writer that ignores coordination could have replaced the name before the rename.
            do {
                guard try Identity(staged) == identity else { throw POSIXError(.ESTALE) }
                if copied { try trash(staged) } else { try Self.publish(staged, at: from) }
                result = .restored
            } catch {
                result = rollback(staged)
            }
        }
        return result
    }

    private func rollback(_ staged: URL) -> UndoResult {
        do { try Self.publish(staged, at: to); return .failed } catch {
            // Preserve the item's name, even if it is already at the filesystem's length limit.
            let folder = to.deletingLastPathComponent().appending(path: "Recovered files \(UUID())", directoryHint: .isDirectory)
            do {
                try Self.publish(staged.deletingLastPathComponent(), at: folder)
                return .recovered(folder.appending(path: staged.lastPathComponent))
            } catch { return .recovered(staged) }
        }
    }
}
