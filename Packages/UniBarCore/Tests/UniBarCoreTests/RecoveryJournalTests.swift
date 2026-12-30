import Foundation
import Testing
@testable import UniBarCore

final class FakeStore: SettingStore {
    var values: [String: SettingValue] = [:]
    var unreadable: Set<String> = []
    var flushFails = false
    func synchronize(domain: String) throws {
        if flushFails { throw CocoaError(.fileWriteUnknown) }
    }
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

    private func temporaryJournal() -> JournalFile {
        JournalFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/recovery.json"))
    }

    @Test func failedFlushKeepsTheOriginalsDespiteCorrectCachedValues() throws {
        let file = temporaryJournal(), store = typicalMac(), saved = journal(store)
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        var restarts = 0
        try file.save(saved)
        _ = try file.update(saved, action: .apply, store: store) { restarts += 1 }
        store.flushFails = true
        for _ in 0..<2 {
            let current = try #require(try file.load())
            #expect(throws: CocoaError.self) {
                try file.update(current, action: .restore, store: store) { restarts += 1 }
            }
            #expect(store.values == typicalMac().values)
            #expect(restarts == 1)
        }
        store.flushFails = false
        let current = try #require(try file.load())
        let result = try file.update(current, action: .restore, store: store) { restarts += 1 }
        #expect(result == .restarted)
        #expect(restarts == 2)
        #expect(try file.load() == nil)
    }

    @Test func failedRestartIsRetriedEvenWhenValuesMatch() throws {
        let file = temporaryJournal(), store = typicalMac(), saved = journal(store)
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        try file.save(saved)
        #expect(throws: POSIXError.self) {
            try file.update(saved, action: .apply, store: store) { throw POSIXError(.ETIMEDOUT) }
        }
        let current = try #require(try file.load())
        var restarts = 0
        let result = try file.update(current, action: .verify(throttled: false), store: store) { restarts += 1 }
        #expect(result == .restarted)
        #expect(restarts == 1)
        #expect(try file.load() == saved)
    }

    @Test func aFailedSaveAfterRestartCannotTriggerARestartLoop() throws {
        let file = temporaryJournal(), store = typicalMac(), saved = journal(store)
        let folder = file.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        var restarts = 0
        try file.save(saved)
        let backup = folder.appending(path: "pending.json")
        #expect(throws: (any Error).self) {
            try file.update(saved, action: .apply, store: store) {
                restarts += 1
                try FileManager.default.moveItem(at: file.url, to: backup)
                try FileManager.default.createDirectory(at: file.url, withIntermediateDirectories: false)
            }
        }
        try FileManager.default.removeItem(at: file.url)
        try FileManager.default.moveItem(at: backup, to: file.url)
        let current = try #require(try file.load())
        let result = try file.update(current, action: .verify(throttled: true), store: store) { restarts += 1 }
        #expect(result == .throttled)
        #expect(restarts == 1)
        #expect(try file.load() == current)
    }

    @Test func exclusiveLockSurvivesJournalReplacementAndReleasesOnFailure() throws {
        let file = temporaryJournal(), other = JournalFile(url: file.url)
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        do {
            try file.withLock {
                try file.save(journal(typicalMac()))
                #expect(throws: POSIXError.self) { try other.withLock(timeout: .zero) {} }
                throw CocoaError(.fileWriteUnknown)
            }
        } catch CocoaError.fileWriteUnknown {}
        let available = try other.withLock(timeout: .zero) { try other.load() }
        #expect(available != nil)
    }

    @Test func damagedJournalUsesConservativeRecoveryWithoutRecapturingOverrides() throws {
        let file = temporaryJournal(), store = typicalMac()
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        try file.withLock {
            try Data("broken".utf8).write(to: file.url)
            store.values["autohide-delay"] = .real(DockProfile.never)
            store.values["launchanim"] = .bool(true)
            let recovery = try #require(try file.loadForRestore())
            #expect(recovery.usedFallback)
            _ = try file.update(recovery.journal, action: .restore, store: store) {}
            #expect(store.values["autohide-delay"] == nil)
            #expect(store.values["autohide"] == .integer(1))
            #expect(store.values["launchanim"] == .bool(true))
            #expect(try file.load() == nil)
        }
    }

    @Test func unreadableJournalIsNotMistakenForMissingOrMalformedData() throws {
        let file = temporaryJournal()
        let folder = file.url.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }
        try file.withLock {
            try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: folder.appending(path: "missing"))
            #expect(throws: CocoaError.self) { try file.loadForRestore() }
        }
    }

    @Test func interruptedFallbackStaysIdentifiableUntilRestorationCompletes() throws {
        let file = temporaryJournal(), store = typicalMac()
        defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
        store.values["autohide-delay"] = .real(DockProfile.never)
        #expect(throws: POSIXError.self) {
            try file.update(.lastResort, action: .restore, store: store) { throw POSIXError(.ETIMEDOUT) }
        }
        let current = try #require(try file.loadForRestore())
        #expect(current.usedFallback)
        _ = try file.update(current.journal, action: .restore, store: store) {}
        #expect(try file.load() == nil)
    }
}
