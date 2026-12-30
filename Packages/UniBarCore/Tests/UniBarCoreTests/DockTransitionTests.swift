import Foundation
import Testing
import UniBarCore

struct DockTransitionTests {
    /// Interrupt the downgrade before any of the four retired preferences are restored, then after each write.
    @Test(arguments: 0...4) func rescueMidDowngrade(restored: Int) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = JournalFile(url: folder.appending(path: "recovery.json"))
        let store = FakeStore()
        store.values = ["autohide": .bool(false), "autohide-delay": .real(0.35), "launchanim": .bool(true)]
        let original = store.values
        let enhanced = RecoveryJournal(changes: DockProfile.changes(for: .enhanced), store: store, previous: nil, macOSBuild: "", now: .now)
        _ = enhanced.apply(to: store)
        let next = RecoveryJournal(changes: DockProfile.changes(for: .unified), store: store, previous: enhanced, macOSBuild: "", now: .now)
        try file.save(next)
        let retired = enhanced.settings.filter { $0.key != "autohide" }
        #expect(retired.count == 4)
        for setting in retired.prefix(restored) {
            store.write(domain: setting.domain, key: setting.key, value: setting.original)
        }
        try file.withLock {
            let fromDisk = try #require(try file.load())
            _ = try file.update(fromDisk, action: .restore, store: store) {}
        }
        #expect(store.values == original)
        #expect(try file.load() == nil)
    }

    @Test func verificationDuringCooldownDoesNotMutatePreferences() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = JournalFile(url: folder.appending(path: "recovery.json"))
        let store = FakeStore()
        let journal = RecoveryJournal(changes: DockProfile.changes(for: .enhanced), store: store, previous: nil, macOSBuild: "", now: .now)
        try file.save(journal)
        let result = try file.update(journal, action: .verify(throttled: true), store: store) { Issue.record("Unexpected Dock restart") }
        #expect(result == .throttled)
        #expect(store.values.isEmpty)
    }
}
