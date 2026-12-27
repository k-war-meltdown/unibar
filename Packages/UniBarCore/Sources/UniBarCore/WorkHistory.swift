import Foundation

/// One stretch of work on a file.
public struct WorkUse: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    public init(_ start: Date, _ end: Date) { self.start = start; self.end = end }
}

/// A file the user worked on, with its uses from the oldest to the newest.
public struct WorkFile: Codable, Equatable, Sendable {
    public var path: String
    public var app: String
    /// The drive and the file's number on it, so a new name is told apart from another file.
    public var identity: String?
    public var uses: [WorkUse]
    public init(path: String, app: String, identity: String? = nil, uses: [WorkUse]) {
        self.path = path; self.app = app; self.identity = identity; self.uses = uses
    }
}

/// What the user worked on. It stays on this Mac, in a file only the user can read.
public struct WorkHistory: Codable, Equatable, Sendable {
    public var files: [WorkFile]
    /// Closed windows that had no file.
    public var windows: [ClosedWindow]
    public init(files: [WorkFile] = [], windows: [ClosedWindow] = []) { self.files = files; self.windows = windows }

    /// Files from before closed windows were remembered have no list of them.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        files = try values.decode([WorkFile].self, forKey: .files)
        windows = try values.decodeIfPresent([ClosedWindow].self, forKey: .windows) ?? []
    }

    static let shortest: TimeInterval = 15
    static let pause: TimeInterval = 30 * 60
    static let longest: TimeInterval = 60 * 86400
    static let most = 300, mostUses = 60
    static let longestWindow: TimeInterval = 3 * 86400, mostWindows = 60

    public static var standard: URL { URL.applicationSupportDirectory.appending(path: "UniBar/history.json") }

    /// The file behind a window, or nil for web pages, system files, hidden files and temporary files.
    public static func path(from address: String, app: String, home: String) -> String? {
        guard app != "com.apple.finder", let url = URL(string: address), url.isFileURL else { return nil }
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let clean = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard clean != home, clean != "/", clean != "\(home)/Library" else { return nil }
        guard !clean.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0.hasSuffix(".app") }) else { return nil }
        let clouds = ["Mobile Documents/", "CloudStorage/"].map { "\(home)/Library/\($0)" }
        if clean.hasPrefix("\(home)/Library/"), !clouds.contains(where: clean.hasPrefix) { return nil }
        let system = ["/private/", "/tmp/", "/var/", "/System/", "/Library/", "/usr/", "/etc/"]
        return system.contains(where: clean.hasPrefix) ? nil : clean
    }

    /// The file was in front from one moment to another. A short look does not count, and a short break does not start a new use.
    public mutating func note(_ path: String, app: String, identity: String? = nil, from start: Date, to end: Date) {
        guard end.timeIntervalSince(start) >= Self.shortest else { return }
        guard let i = files.firstIndex(where: { $0.path == path }) else {
            files.append(WorkFile(path: path, app: app, identity: identity, uses: [WorkUse(start, end)]))
            return
        }
        files[i].app = app
        files[i].identity = identity ?? files[i].identity
        var uses = files[i].uses.filter { $0.end <= end }           // later ones come from a clock that was wrong
        if let last = uses.last, start.timeIntervalSince(last.end) < Self.pause { uses[uses.count - 1].end = end } else { uses.append(WorkUse(start, end)) }
        files[i].uses = Array(uses.suffix(Self.mostUses))
    }

    /// A window without a file was closed. `used` is how long it was in front altogether.
    public mutating func close(_ title: String, app: String, name: String, used: TimeInterval, last: Date) {
        guard used >= Self.shortest else { return }
        let window = ClosedWindow(title: title, app: app, name: name, last: last)
        windows.removeAll { $0.id == window.id }
        windows.append(window)
        windows = recentWindows(at: windows.map(\.last).max() ?? last)
    }

    /// Three days and sixty windows, however rarely the history is cleaned.
    public func recentWindows(at now: Date) -> [ClosedWindow] {
        Array(windows.filter { (-60...Self.longestWindow).contains(now.timeIntervalSince($0.last)) }.sorted { $0.last < $1.last }.suffix(Self.mostWindows))
    }

    /// Nothing of this app is remembered any more.
    public mutating func forget(app: String) {
        files.removeAll { $0.app == app }
        windows.removeAll { $0.app == app }
    }

    /// The window shows another path, and the old file is gone. Only the same file under a new name takes over history, pin and hiding.
    public mutating func rename(_ old: String, to new: String, identity: String?, settings: inout UniBarSettings) -> Bool {
        guard old != new, let identity, let from = files.firstIndex(where: { $0.path == old }), files[from].identity == identity else { return false }
        var file = files.remove(at: from)
        file.path = new
        files.removeAll { $0.path == new }           // it was replaced by this file
        files.append(file)
        for list in [\UniBarSettings.continuePinned, \UniBarSettings.continueHidden] where settings[keyPath: list].contains(old) {
            settings[keyPath: list].removeAll { $0 == new }
            settings[keyPath: list] = settings[keyPath: list].map { $0 == old ? new : $0 }
        }
        return true
    }

    public mutating func prune(now: Date, keeping pinned: Set<String>) {
        func last(_ file: WorkFile) -> Date { file.uses.last?.end ?? .distantPast }
        for i in files.indices { files[i].uses.removeAll { $0.end > now.addingTimeInterval(60) } }
        windows = recentWindows(at: now)
        files.removeAll { !pinned.contains($0.path) && now.timeIntervalSince(last($0)) > Self.longest }
        guard files.count > Self.most else { return }
        let newest = files.sorted { a, b in
            let pins = (pinned.contains(a.path), pinned.contains(b.path))
            return pins.0 == pins.1 ? last(a) > last(b) : pins.0
        }
        let kept = Set(newest.prefix(Self.most).map(\.path))
        files.removeAll { !kept.contains($0.path) }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path(percentEncoded: false))
    }

    public static func load(from url: URL) -> WorkHistory {
        guard let data = try? Data(contentsOf: url) else { return WorkHistory() }
        return (try? JSONDecoder().decode(WorkHistory.self, from: data)) ?? WorkHistory()
    }
}
