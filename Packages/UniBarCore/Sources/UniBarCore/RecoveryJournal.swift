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

    public init(domain: String, key: String, original: SettingValue, applied: SettingValue) {
        self.domain = domain
        self.key = key
        self.original = original
        self.applied = applied
    }
}

/// What the Mac looked like before UniBar changed it.
public struct RecoveryJournal: Codable, Equatable, Sendable {
    public var version = 1
    public var macOSBuild: String
    public var savedAt: Date
    public var settings: [SavedSetting]

    /// Reads the current values. After a crash `previous` still holds the true originals, so those win.
    public init(changes: [(domain: String, key: String, value: SettingValue)], store: some SettingStore,
                previous: RecoveryJournal?, macOSBuild: String, now: Date) {
        self.macOSBuild = macOSBuild
        savedAt = now
        settings = changes.compactMap { change in
            let old = previous?.settings.first { $0.domain == change.domain && $0.key == change.key }
            guard let original = old?.original ?? store.read(domain: change.domain, key: change.key) else { return nil }
            return SavedSetting(domain: change.domain, key: change.key, original: original, applied: change.value)
        }
        // Settings only the previous mode used go back to their originals.
        for old in previous?.settings ?? [] where !settings.contains(where: { $0.domain == old.domain && $0.key == old.key }) {
            settings.append(SavedSetting(domain: old.domain, key: old.key, original: old.original, applied: old.original))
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
        var changed = false
        for setting in settings where store.read(domain: setting.domain, key: setting.key)?.means(setting.applied) == false {
            store.write(domain: setting.domain, key: setting.key, value: setting.applied)
            changed = true
        }
        return changed
    }

    /// Puts every original back. A value the user changed in the meantime is left alone.
    public func restore(to store: some SettingStore) -> Bool {
        var changed = false
        for setting in settings {
            guard store.read(domain: setting.domain, key: setting.key)?.means(setting.applied) == true,
                  !setting.original.means(setting.applied) else { continue }
            store.write(domain: setting.domain, key: setting.key, value: setting.original)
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
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(RecoveryJournal.self, from: Data(contentsOf: url))
    }

    /// Writes a new file, forces it onto the disk, then swaps it in, so a crash never leaves half a journal.
    public func save(_ journal: RecoveryJournal) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let draft = folder.appending(path: "recovery.draft")
        try JSONEncoder().encode(journal).write(to: draft)
        let handle = try FileHandle(forUpdating: draft)
        _ = fcntl(handle.fileDescriptor, F_FULLFSYNC)
        try handle.close()
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public func delete() throws {
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }
}
