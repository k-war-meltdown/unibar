import Foundation
import Testing
@testable import UniBarCore

struct WorkHistoryTests {
    let start = Date(timeIntervalSince1970: 1_798_200_000)
    let home = "/Users/me"
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }

    @Test func aFileCountsOnlyAfterFifteenSecondsInFront() {
        var history = WorkHistory()
        history.note("/Users/me/a.txt", app: "edit", from: start, to: start.addingTimeInterval(14))
        #expect(history.files.isEmpty)
        history.note("/Users/me/a.txt", app: "edit", from: start, to: start.addingTimeInterval(15))
        #expect(history.files.map(\.path) == ["/Users/me/a.txt"])
    }
    @Test func goingBackAndForthIsOneUse() {
        var history = WorkHistory()
        history.note("/Users/me/a.txt", app: "edit", from: at(0), to: at(5))
        history.note("/Users/me/a.txt", app: "edit", from: at(20), to: at(25))
        #expect(history.files[0].uses == [WorkUse(at(0), at(25))])
        history.note("/Users/me/a.txt", app: "edit", from: at(90), to: at(95))
        #expect(history.files[0].uses == [WorkUse(at(0), at(25)), WorkUse(at(90), at(95))])
    }
    @Test func theAppThatUsedTheFileLastIsRemembered() {
        var history = WorkHistory()
        history.note("/Users/me/a.txt", app: "edit", from: at(0), to: at(5))
        history.note("/Users/me/a.txt", app: "code", from: at(60), to: at(65))
        #expect(history.files.count == 1)
        #expect(history.files[0].app == "code")
    }
    @Test(arguments: [("file:///Users/me/Documents/My%20Plan.txt", "/Users/me/Documents/My Plan.txt"),
                      ("file:///Volumes/Disk/a.swift", "/Volumes/Disk/a.swift"),
                      ("file:///Users/me/Library/Mobile%20Documents/com~apple~CloudDocs/a.pages", "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/a.pages"),
                      ("file:///Users/me/Library/CloudStorage/Box/a.pdf", "/Users/me/Library/CloudStorage/Box/a.pdf")])
    func realFilesAreKept(address: String, path: String) {
        #expect(WorkHistory.path(from: address, app: "edit", home: home) == path)
    }
    @Test(arguments: ["https://bank.example/account", "", "not an address", "file:///Users/me/Library/Preferences/a.plist",
                      "file:///Users/me/.ssh/id", "file:///private/var/folders/x/a.txt", "file:///tmp/a.txt", "file:///private/tmp/a.txt",
                      "file:///Applications/Mail.app/", "file:///Applications/Mail.app/Contents/help.html", "file:///Users/me/",
                      "file:///Users/me/Library/"])
    func webPagesSystemFilesAndSecretsAreNeverKept(address: String) {
        #expect(WorkHistory.path(from: address, app: "edit", home: home) == nil)
    }
    @Test func finderWindowsAreNotWork() {
        #expect(WorkHistory.path(from: "file:///Users/me/Documents/", app: "com.apple.finder", home: home) == nil)
    }
    @Test func aRenamedFileKeepsItsHistoryItsPinAndItsHiding() {
        for list in [\UniBarSettings.continuePinned, \UniBarSettings.continueHidden] {
            var history = WorkHistory(), settings = UniBarSettings()
            history.note("/Users/me/a.txt", app: "edit", identity: "disk-7", from: at(0), to: at(5))
            settings[keyPath: list] = ["/Users/me/x.txt", "/Users/me/a.txt"]
            #expect(history.rename("/Users/me/a.txt", to: "/Users/me/b.txt", identity: "disk-7", settings: &settings))
            #expect(history.files.map(\.path) == ["/Users/me/b.txt"])
            #expect(history.files[0].uses == [WorkUse(at(0), at(5))])
            #expect(settings[keyPath: list] == ["/Users/me/x.txt", "/Users/me/b.txt"])
        }
    }
    @Test func anotherFileInTheSameWindowIsNoRename() {
        var history = WorkHistory(), settings = UniBarSettings()
        history.note("/Users/me/a.txt", app: "edit", identity: "disk-7", from: at(0), to: at(5))
        history.note("/Users/me/c.txt", app: "edit", identity: nil, from: at(0), to: at(5))
        settings.continuePinned = ["/Users/me/a.txt"]
        let before = history
        #expect(!history.rename("/Users/me/a.txt", to: "/Users/me/b.txt", identity: "disk-8", settings: &settings))
        #expect(!history.rename("/Users/me/c.txt", to: "/Users/me/b.txt", identity: nil, settings: &settings))
        #expect(history == before)
        #expect(settings.continuePinned == ["/Users/me/a.txt"])
    }
    @Test func aClockThatWasWrongDoesNoLastingHarm() {
        var history = WorkHistory()
        history.note("/Users/me/a.txt", app: "edit", from: at(300_000), to: at(300_010))
        history.note("/Users/me/a.txt", app: "edit", from: at(0), to: at(5))
        #expect(history.files[0].uses == [WorkUse(at(0), at(5))])
        history.note("/Users/me/b.txt", app: "edit", from: at(300_000), to: at(300_010))
        history.prune(now: at(10), keeping: [])
        #expect(history.files.map(\.path) == ["/Users/me/a.txt"])
    }
    @Test func oldFilesAreForgottenButPinnedOnesStay() {
        var history = WorkHistory()
        history.note("/Users/me/old.txt", app: "edit", from: at(0), to: at(5))
        history.note("/Users/me/pin.txt", app: "edit", from: at(0), to: at(5))
        history.prune(now: start.addingTimeInterval(61 * 86400), keeping: ["/Users/me/pin.txt"])
        #expect(history.files.map(\.path) == ["/Users/me/pin.txt"])
    }
    @Test func itNeverHoldsMoreThan300Files() {
        var history = WorkHistory()
        for i in 0..<350 { history.note("/Users/me/\(i).txt", app: "edit", from: at(Double(i)), to: at(Double(i) + 0.5)) }
        history.prune(now: at(400), keeping: ["/Users/me/0.txt"])
        #expect(history.files.count == 300)
        #expect(history.files.contains { $0.path == "/Users/me/0.txt" })
        #expect(history.files.contains { $0.path == "/Users/me/349.txt" })
        #expect(!history.files.contains { $0.path == "/Users/me/1.txt" })
    }
    @Test func itSurvivesARestartAndABrokenFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/history.json")
        var history = WorkHistory()
        history.note("/Users/me/a.txt", app: "edit", from: at(0), to: at(5))
        try history.save(to: url)
        #expect(WorkHistory.load(from: url) == history)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)               // only this user can read it
        try Data("nonsense".utf8).write(to: url)
        #expect(WorkHistory.load(from: url) == WorkHistory())
    }
}
