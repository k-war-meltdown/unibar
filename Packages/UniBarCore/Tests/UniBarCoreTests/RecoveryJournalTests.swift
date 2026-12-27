import Foundation
import Testing
@testable import UniBarCore

final class FakeStore: SettingStore {
    var values: [String: SettingValue] = [:]
    var unreadable: Set<String> = []
    func read(domain: String, key: String) -> SettingValue? { unreadable.contains(key) ? nil : values[key] ?? .absent }
    func write(domain: String, key: String, value: SettingValue) { values[key] = value == .absent ? nil : value }
}

struct RecoveryJournalTests {
    let dock = "com.apple.dock"
    var changes: [(domain: String, key: String, value: SettingValue)] {
        [(dock, "autohide", .bool(true)), (dock, "autohide-delay", .real(1_000_000)), (dock, "no-bouncing", .bool(true))]
    }
    /// Typical Dock settings before UniBar changes them.
    func typicalMac() -> FakeStore {
        let store = FakeStore()
        store.values = ["autohide": .integer(1), "autohide-delay": .real(0)]
        return store
    }
    func journal(_ store: FakeStore, previous: RecoveryJournal? = nil) -> RecoveryJournal {
        RecoveryJournal(changes: changes, store: store, previous: previous, macOSBuild: "26C91", now: Date(timeIntervalSince1970: 0))
    }

    @Test func restoreGivesBackExactValuesAndDeletesNewKeys() {
        let store = typicalMac(), before = store.values, saved = journal(store)
        #expect(saved.apply(to: store))
        #expect(store.values["autohide-delay"] == .real(1_000_000))
        #expect(saved.restore(to: store))
        #expect(store.values == before)
    }
    @Test func startingAgainAfterACrashKeepsTheTrueOriginals() {
        let store = typicalMac(), before = store.values, first = journal(store)
        _ = first.apply(to: store)
        let second = journal(store, previous: first)      // UniBar crashed and was opened again
        #expect(second.settings == first.settings)
        #expect(second.apply(to: store) == false)         // nothing to change, so no Dock restart
        _ = second.restore(to: store)
        #expect(store.values == before)
    }
    @Test func aValueTheUserChangedMeanwhileIsLeftAlone() {
        let store = typicalMac(), saved = journal(store)
        _ = saved.apply(to: store)
        store.values["autohide-delay"] = .real(0.5)
        _ = saved.restore(to: store)
        #expect(store.values["autohide-delay"] == .real(0.5))
        #expect(store.values["no-bouncing"] == nil)
    }
    @Test func aSettingThatCannotBePutBackIsNeverTouched() {
        let store = typicalMac()
        store.unreadable = ["no-bouncing"]
        #expect(!journal(store).settings.contains { $0.key == "no-bouncing" })
    }
    @Test func changingModePutsUnusedSettingsBack() {
        let store = typicalMac(), before = store.values
        let strong = RecoveryJournal(changes: DockProfile.changes(for: .enhanced), store: store, previous: nil, macOSBuild: "", now: .now)
        _ = strong.apply(to: store)
        let mild = RecoveryJournal(changes: DockProfile.changes(for: .unified), store: store, previous: strong, macOSBuild: "", now: .now)
        _ = mild.apply(to: store)
        #expect(store.values["autohide-delay"] == .real(0))
        #expect(store.values["launchanim"] == nil)
        _ = mild.restore(to: store)
        #expect(store.values == before)
    }
    @Test func lastResortRemovesOnlyWhatUniBarWrites() {
        let store = typicalMac()
        store.values["autohide-delay"] = .real(1_000_000)
        store.values["launchanim"] = .bool(true)          // the user's own choice
        _ = RecoveryJournal.lastResort.restore(to: store)
        #expect(store.values["autohide-delay"] == nil)
        #expect(store.values["launchanim"] == .bool(true))
    }
    @Test func fileSurvivesARoundTripAndMissingOrBrokenFilesAreHandled() throws {
        let file = JournalFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/recovery.json"))
        #expect(try file.load() == nil)
        let saved = journal(typicalMac())
        try file.save(saved)
        #expect(try file.load() == saved)
        try Data("not a journal".utf8).write(to: file.url)
        #expect(throws: DecodingError.self) { try file.load() }
        try file.delete()
        #expect(try file.load() == nil)
    }
    @Test func valueKindsComeBackUnchanged() {
        for value: SettingValue in [.absent, .bool(true), .bool(false), .integer(1), .real(0), .real(0.25), .text("bottom")] {
            #expect(SettingValue(plist: value.plist) == value)
        }
        #expect(SettingValue(plist: [1, 2]) == nil)
        #expect(SettingValue.bool(true).means(.integer(1)))
        #expect(!SettingValue.absent.means(.bool(false)))
    }
}
