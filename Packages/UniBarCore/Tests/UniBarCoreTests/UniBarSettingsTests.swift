import Foundation
import Testing
@testable import UniBarCore

struct UniBarSettingsTests {
    func file() -> SettingsFile { SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json")) }

    @Test func aMissingFileGivesDefaults() { #expect(file().load() == UniBarSettings()) }
    @Test func aMissingFieldGetsItsDefault() throws {
        let f = file()
        try f.save(UniBarSettings())
        try Data(#"{"size":"large","unknown":1}"#.utf8).write(to: f.url)
        let loaded = f.load()
        #expect(loaded.size == .large)
        #expect(loaded.titles == .app)
    }
    @Test func aBrokenFileIsKeptAndDefaultsAreUsed() throws {
        let f = file()
        try f.save(UniBarSettings())
        try Data("nonsense".utf8).write(to: f.url)
        #expect(f.load() == UniBarSettings())
        #expect(FileManager.default.fileExists(atPath: f.url.deletingLastPathComponent().appending(path: "settings.broken.json").path))
    }
    @Test func changesSurviveSaving() throws {
        let f = file()
        var s = UniBarSettings()
        s.pinned = ["a", "b"]; s.shortcuts["search"] = KeyCombo(keyCode: 46, modifiers: 6400)
        try f.save(s)
        #expect(f.load() == s)
    }
}

extension UniBarSettingsTests {
    @Test func unreadableSettingsDoNotAuthorizeSavingDefaults() throws {
        let f = file()
        let folder = f.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try f.loadForEditing() == UniBarSettings())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: f.url, withDestinationURL: folder.appending(path: "missing"))
        #expect(throws: (any Error).self) { try f.loadForEditing() }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: f.url.path).hasSuffix("missing"))
    }

    @Test func readOnlyHelperAndRepeatedCorruptionPreserveBackups() throws {
        let f = file()
        let folder = f.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let backup = folder.appending(path: "settings.broken.json")
        try Data("old".utf8).write(to: backup)
        try Data("new".utf8).write(to: f.url)
        #expect(throws: (any Error).self) { try f.read() }
        #expect(try String(contentsOf: f.url, encoding: .utf8) == "new")
        #expect(try f.loadForEditing() == UniBarSettings())
        #expect(try String(contentsOf: backup, encoding: .utf8) == "old")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(try files.map { try String(contentsOf: $0, encoding: .utf8) }.sorted() == ["new", "old"])
    }

    @Test func invalidShortcutsAreIgnoredIndividually() throws {
        let f = file()
        defer { try? FileManager.default.removeItem(at: f.url.deletingLastPathComponent()) }
        try f.save(UniBarSettings())
        let bad = """
        {"size":"large","shortcuts":{
            "launcher":{"keyCode":-1,"modifiers":6400},
            "keyboard":{"keyCode":18446744073709551615,"modifiers":6400},
            "switcher":{"keyCode":128,"modifiers":6400},
            "emergency":{"keyCode":46,"modifiers":-1},
            "snapLeft":{"keyCode":46,"modifiers":4294967296},
            "valid":{"keyCode":46,"modifiers":6400}}}
        """
        try Data(bad.utf8).write(to: f.url)
        let loaded = try f.read()
        #expect(loaded.size == .large)
        #expect(loaded.shortcuts == ["valid": KeyCombo(keyCode: 46, modifiers: 6400)])
    }
}
