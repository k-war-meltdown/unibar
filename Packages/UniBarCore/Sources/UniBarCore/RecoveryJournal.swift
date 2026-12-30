import Foundation

/// The value of one macOS setting. `absent` means the key did not exist, so restoring it deletes the key.
public enum SettingValue: Codable, Equatable, Sendable {
    case absent
    case bool(Bool)
    case integer(Int)
    case real(Double)
    case text(String)

    /// Returns nil for a kind of value UniBar never changes, such as a list.
    public init?(plist value: Any?) {
        guard let value else { self = .absent; return }
        if CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID(), let flag = value as? Bool { self = .bool(flag); return }
        if let number = value as? NSNumber {
            self = CFNumberIsFloatType(number) ? .real(number.doubleValue) : .integer(number.intValue)
            return
        }
        guard let text = value as? String else { return nil }
        self = .text(text)
    }

    public var plist: CFPropertyList? {
        switch self {
        case .absent: nil
        case .bool(let flag): flag as CFBoolean
        case .integer(let number): number as CFNumber
        case .real(let number): number as CFNumber
        case .text(let text): text as CFString
        }
    }

    /// macOS may store `true` as 1 and 5 as 5.0, so compare what the value means.
    public func means(_ other: SettingValue) -> Bool {
        if self == other { return true }
        guard let a = number, let b = other.number else { return false }
        return abs(a - b) < 0.001
    }

    private var number: Double? {
        switch self {
        case .bool(let flag): flag ? 1 : 0
        case .integer(let number): Double(number)
        case .real(let number): number
        case .absent, .text: nil
        }
    }
}

public protocol SettingStore {
    /// Returns nil for a value UniBar could not put back exactly, so that setting is never touched.
    func read(domain: String, key: String) -> SettingValue?
    func write(domain: String, key: String, value: SettingValue)
    /// Flush outstanding writes and refresh cached values, including when a previous attempt failed.
    func synchronize(domain: String) throws
}

extension SettingStore {
    public func synchronize(domain: String) throws {}
}

struct NoSettings: SettingStore {
    func read(domain: String, key: String) -> SettingValue? { nil }
    func write(domain: String, key: String, value: SettingValue) {}
}

public struct SavedSetting: Codable, Equatable, Sendable {
    public var domain: String
    public var key: String
    public var original: SettingValue
    public var applied: SettingValue
    // Keep the old applied value identifiable until the previous mode's changes have been undone.
    fileprivate var restoreOnly: Bool?

    public init(domain: String, key: String, original: SettingValue, applied: SettingValue) {
        self.domain = domain
        self.key = key
        self.original = original
        self.applied = applied
    }

    fileprivate func target(in store: some SettingStore, restoring: Bool) -> SettingValue? {
        guard let current = store.read(domain: domain, key: key) else { return nil }
        if restoring || restoreOnly == true {
            return current.means(applied) && !current.means(original) ? original : nil
        }
        return current.means(applied) ? nil : applied
    }
}

/// What the Mac looked like before UniBar changed it.
public struct RecoveryJournal: Codable, Equatable, Sendable {
    public var version = 1
    public var macOSBuild: String
    public var savedAt: Date
    public var settings: [SavedSetting]
    // Optional so journals written before restart tracking remain readable.
    fileprivate var restartPending: Bool?

    /// Reads the current values. After a crash `previous` still holds the true originals, so those win.
    public init(changes: [(domain: String, key: String, value: SettingValue)], store: some SettingStore,
                previous: RecoveryJournal?, macOSBuild: String, now: Date) {
        self.macOSBuild = macOSBuild
        savedAt = now
        restartPending = previous?.restartPending
        settings = changes.compactMap { change in
            let old = previous?.settings.first { $0.domain == change.domain && $0.key == change.key }
            guard let original = old?.original ?? store.read(domain: change.domain, key: change.key) else { return nil }
            return SavedSetting(domain: change.domain, key: change.key, original: original, applied: change.value)
        }
        // Settings only the previous mode used go back to their originals.
        for old in previous?.settings ?? [] where !settings.contains(where: { $0.domain == old.domain && $0.key == old.key }) {
            var retired = old
            retired.restoreOnly = true
            settings.append(retired)
        }
    }

    /// Used when the saved file cannot be read: removes only values that UniBar itself writes.
    public static var lastResort: RecoveryJournal {
        var journal = RecoveryJournal(changes: [], store: NoSettings(), previous: nil, macOSBuild: "", now: .distantPast)
        journal.settings = DockProfile.changes(for: .enhanced).filter { $0.key != "autohide" }.map {
            SavedSetting(domain: $0.domain, key: $0.key, original: .absent, applied: $0.value)
        }
        return journal
    }

    public func apply(to store: some SettingStore) -> Bool {
        update(store, restoring: false, beforeFirstWrite: {})
    }

    /// Puts every original back. A value the user changed in the meantime is left alone.
    public func restore(to store: some SettingStore) -> Bool {
        update(store, restoring: true, beforeFirstWrite: {})
    }

    fileprivate func update(_ store: some SettingStore, restoring: Bool, beforeFirstWrite: () throws -> Void) rethrows -> Bool {
        var changed = false
        for setting in settings {
            guard let target = setting.target(in: store, restoring: restoring) else { continue }
            if !changed { try beforeFirstWrite() }
            store.write(domain: setting.domain, key: setting.key, value: target)
            changed = true
        }
        return changed
    }
}

public struct JournalFile: Sendable {
    public let url: URL
    public init(url: URL) { self.url = url }

    public static var standard: JournalFile {
        JournalFile(url: URL.applicationSupportDirectory.appending(path: "UniBar/recovery.json"))
    }

    public func load() throws -> RecoveryJournal? {
        do { return try JSONDecoder().decode(RecoveryJournal.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile {
            var info = stat()
            guard lstat(url.path, &info) != 0, errno == ENOENT else { throw CocoaError(.fileReadNoSuchFile) }
            return nil
        }
    }

    /// Only a malformed journal permits the conservative fallback. An I/O error may be temporary.
    public func loadForRestore() throws -> (journal: RecoveryJournal, usedFallback: Bool)? {
        do {
            guard let journal = try load() else { return nil }
            return (journal, journal.savedAt == .distantPast && journal.macOSBuild.isEmpty)
        } catch is DecodingError {
            return (.lastResort, true)
        }
    }

    /// Keep a stable lock inode across atomic journal replacements. Both UniBar and Rescue
    /// take it before reading originals, and release it only after restart and cleanup.
    public func withLock<T>(timeout: Duration = .seconds(5), _ body: () throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let path = url.appendingPathExtension("lock").path
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            guard code == EWOULDBLOCK || code == EINTR else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            guard ContinuousClock.now < deadline else { throw POSIXError(.ETIMEDOUT) }
            Thread.sleep(forTimeInterval: 0.02)
        }
        // Removal can unlink the lock while a different process waits on its old inode.
        var held = stat(), current = stat()
        guard fstat(descriptor, &held) == 0, lstat(path, &current) == 0,
              held.st_dev == current.st_dev, held.st_ino == current.st_ino else { throw POSIXError(.ESTALE) }
        return try body()
    }

    public enum Action: Equatable, Sendable { case apply, verify(throttled: Bool), restore }
    public enum Result: Equatable, Sendable { case unchanged, restarted, throttled, incomplete }

    /// Record the need for a restart before the first write. A retry must still restart the Dock
    /// when the previous attempt wrote every setting and failed at the very last step.
    public func update(_ journal: RecoveryJournal, action: Action, store: some SettingStore, restart: () throws -> Void) throws -> Result {
        let restoring = action == .restore
        var saved = journal
        if action == .verify(throttled: true) {
            // The restart can succeed even if saving its completion fails. Its own launch
            // notification must never trigger another restart through that stale marker.
            if saved.restartPending == true || saved.settings.contains(where: { $0.target(in: store, restoring: false) != nil }) {
                return .throttled
            }
        } else {
            _ = try journal.update(store, restoring: restoring) {
                if saved.restartPending != true {
                    saved.restartPending = true
                    try save(saved)
                }
            }
        }
        let restartNeeded = saved.restartPending == true
        if restartNeeded {
            // A cached read can look correct after CFPreferencesSynchronize failed.
            // Retry the flush even when no further write was necessary.
            for domain in Set(saved.settings.map(\.domain)) { try store.synchronize(domain: domain) }
            try restart()
            saved.restartPending = nil
        }
        let complete = saved.settings.allSatisfy {
            $0.target(in: store, restoring: restoring) == nil && store.read(domain: $0.domain, key: $0.key) != nil
        }
        if restoring && complete {
            try delete()
        } else {
            if complete { saved.settings.removeAll { $0.restoreOnly == true } }
            if saved != journal || restartNeeded { try save(saved) }
        }
        guard complete else { return .incomplete }
        return restartNeeded ? .restarted : .unchanged
    }

    /// Writes a new file, forces it onto the disk, then swaps it in, so a crash never leaves half a journal.
    public func save(_ journal: RecoveryJournal) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let draft = folder.appending(path: "recovery-\(UUID()).draft")
        try JSONEncoder().encode(journal).write(to: draft, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: draft) }
        let handle = try FileHandle(forUpdating: draft)
        if fcntl(handle.fileDescriptor, F_FULLFSYNC) != 0 { try handle.synchronize() }
        try handle.close()
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public func delete() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
