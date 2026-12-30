import Foundation
import Testing
@testable import UniBarCore

struct FolderTransferTests {
    private func fixture(_ test: (URL, URL) throws -> Void) throws {
        let disk = FileManager.default
        let folder = disk.temporaryDirectory.appending(path: "unibar-\(UUID())", directoryHint: .isDirectory)
        try disk.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? disk.removeItem(at: folder) }
        let source = folder.appending(path: "source"), destination = folder.appending(path: "destination")
        try Data("original".utf8).write(to: source)
        try test(source, destination)
    }

    @Test(arguments: [true, false]) func undoSkipsReplacements(copy: Bool) throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: copy)
            try Data("replacement".utf8).write(to: to, options: .atomic)
            #expect(!transfer.undo { _ in Issue.record("Tried to trash a replacement") })
            #expect(try String(contentsOf: to, encoding: .utf8) == "replacement")
            #expect(FileManager.default.fileExists(atPath: from.path) == copy)
        }
    }

    @Test func replacementDuringTrashIsUntouched() throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: true)
            let result = transfer.undo { staged in
                try Data("replacement".utf8).write(to: to, options: .atomic)
                #expect(try String(contentsOf: staged, encoding: .utf8) == "original")
                try FileManager.default.removeItem(at: staged)
            }
            #expect(result)
            #expect(try String(contentsOf: to, encoding: .utf8) == "replacement")
        }
    }

    @Test(arguments: [true, false]) func replacementBetweenCheckAndClaimIsReturned(copy: Bool) throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: copy)
            let result = transfer.undoResult(beforeClaim: {
                try Data("replacement".utf8).write(to: to, options: .atomic)
            }, trash: { _ in Issue.record("Tried to trash a replacement") })
            #expect(result == .failed)
            #expect(try String(contentsOf: to, encoding: .utf8) == "replacement")
            #expect(FileManager.default.fileExists(atPath: from.path) == copy)
        }
    }

    @Test(arguments: [true, false]) func trashFailureRetainsBothItems(occupied: Bool) throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: true)
            let result = transfer.undoResult { _ in
                if occupied { try Data("replacement".utf8).write(to: to) }
                throw CocoaError(.fileWriteUnknown)
            }
            if occupied {
                guard case .recovered(let recovered) = result else { Issue.record("Missing recovery location"); return }
                #expect(try String(contentsOf: recovered, encoding: .utf8) == "original")
                #expect(try String(contentsOf: to, encoding: .utf8) == "replacement")
            } else {
                #expect(result == .failed)
                #expect(try String(contentsOf: to, encoding: .utf8) == "original")
            }
            let files = try FileManager.default.contentsOfDirectory(atPath: from.deletingLastPathComponent().path)
            #expect(!files.contains { $0.hasPrefix(".unibar-") })
        }
    }

    @Test func occupiedOriginalNameIsPreserved() throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: false)
            try Data("other".utf8).write(to: from)
            #expect(!transfer.undo())
            #expect(try String(contentsOf: from, encoding: .utf8) == "other")
            #expect(try String(contentsOf: to, encoding: .utf8) == "original")
        }
    }

    @Test(arguments: [true, false]) func undoRestoresAnUnchangedTransfer(copy: Bool) throws {
        try fixture { from, to in
            let transfer = try FolderTransfer.perform(from: from, to: to, copy: copy)
            let result = transfer.undo { url in
                #expect(copy)
                try FileManager.default.removeItem(at: url)
            }
            #expect(result)
            #expect(!FileManager.default.fileExists(atPath: to.path))
            #expect(try String(contentsOf: from, encoding: .utf8) == "original")
        }
    }

    @Test(arguments: [true, false]) func failedCopyCleansOnlyThePrivateDraft(failDuringCopy: Bool) throws {
        try fixture { from, to in
            #expect(throws: (any Error).self) {
                try FolderTransfer.perform(from: from, to: to, copy: true) { _, draft in
                    try Data("draft".utf8).write(to: draft)
                    try Data("other".utf8).write(to: to)
                    if failDuringCopy { throw CocoaError(.fileWriteUnknown) }
                }
            }
            #expect(try String(contentsOf: to, encoding: .utf8) == "other")
            let files = try FileManager.default.contentsOfDirectory(atPath: from.deletingLastPathComponent().path)
            #expect(files.sorted() == ["destination", "source"])
        }
    }
}
