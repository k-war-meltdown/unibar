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
