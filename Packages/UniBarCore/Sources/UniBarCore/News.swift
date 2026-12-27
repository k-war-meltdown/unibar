import Foundation

/// What an app has to say while the user is somewhere else, the most urgent first.
public enum AppSign: Int, Comparable, Sendable {
    /// It asks for attention itself.
    case asks
    /// Its progress ran to the end.
    case finished
    /// Its progress went away before the end.
    case ended
    /// A window the user wanted to hear about has another title.
    case changed
    /// Its unread number grew.
    case unread
    public static func < (a: AppSign, b: AppSign) -> Bool { a.rawValue < b.rawValue }
}

public struct AppNews: Equatable, Sendable, Identifiable {
    public var app: String
    /// Set only when one window is meant. macOS tells badges and progress for a whole app.
    public var window: Int?
    public var sign: AppSign
    /// When it began. The longest waiting one comes first.
    public var at: Date
    /// When there was more of the same.
    public var latest: Date
    public var id: String { "\(app)/\(window ?? 0)" }
    public init(app: String, window: Int?, sign: AppSign, at: Date) { self.app = app; self.window = window; self.sign = sign; self.at = at; latest = at }
}

/// Keeps what the user has not seen yet. It only says what a clear sign says, and never guesses from the load of the Mac.
public struct NewsDesk: Equatable, Sendable {
    public private(set) var items: [AppNews] = []
    /// Progress is looked at every few seconds, so its last moment is often missed.
    private static let nearlyDone = 0.9
    public init() {}

    /// One line for each app or window: the most urgent first, and of those the one that waits longest.
    public var list: [AppNews] { list(since: .distantPast) }
    public func list(since start: Date) -> [AppNews] {
        Dictionary(grouping: items.filter { $0.latest >= start }, by: \.id).values.compactMap { $0.min { $0.sign < $1.sign } }
            .sorted { ($0.sign, $0.at, $0.id) < ($1.sign, $1.at, $1.id) }
    }

    public func apps(_ sign: AppSign) -> Set<String> { Set(items.filter { $0.sign == sign }.map(\.app)) }

    public mutating func add(_ sign: AppSign, app: String, window: Int? = nil, at now: Date) {
        if let i = items.firstIndex(where: { $0.app == app && $0.window == window && $0.sign == sign }) { items[i].latest = now; return }
        items.append(AppNews(app: app, window: window, sign: sign, at: now))
    }
    /// The app takes something back.
    public mutating func remove(_ sign: AppSign, app: String) { items.removeAll { $0.app == app && $0.sign == sign } }

    /// The user is in the app now. News of a watched window waits until that window is in front.
    public mutating func seen(_ app: String, window: Int?) { items.removeAll { $0.app == app && ($0.window == nil || $0.window == window) } }
    public mutating func closed(window: Int) { items.removeAll { $0.window == window } }
    public mutating func keep(_ running: Set<String>) { items.removeAll { !running.contains($0.app) } }

    public mutating func read(progress old: [String: Double], now new: [String: Double], front: String?, at now: Date) {
        for app in new.keys { remove(.finished, app: app); remove(.ended, app: app) }
        for (app, last) in old where new[app] == nil && app != front { add(last >= Self.nearlyDone ? .finished : .ended, app: app, at: now) }
    }

    public mutating func read(badges old: [String: String], now new: [String: String], front: String?, at now: Date) {
        for app in apps(.unread) where new[app] == nil { remove(.unread, app: app) }
        for (app, badge) in new where app != front && Self.grew(old[app], badge) { add(.unread, app: app, at: now) }
    }

    static func grew(_ old: String?, _ new: String) -> Bool {
        guard let old else { return true }
        if let a = Int(old), let b = Int(new) { return b > a }
        return old != new
    }
}

/// "Tell Me When It Changes": a title that keeps moving counts when it comes to rest. Times are in seconds.
public struct TitleWatch: Equatable, Sendable {
    public static let rest = 3.0
    private var last: Double?
    public init() {}
    public mutating func changed(at now: Double) { last = now }
    public func isDue(at now: Double) -> Bool { last.map { now - $0 >= Self.rest } ?? false }
}

/// Notices that the user was away, from the time of the last key, click or movement. It needs no notice about the lock screen.
public struct AwayWatch: Equatable, Sendable {
    public struct Break: Equatable, Sendable { public var from: Date; public var to: Date; public var window: Int? }
    private static let shortest: TimeInterval = 20 * 60, longest: TimeInterval = 2 * 3600
    public private(set) var last: Break?
    private var input: Date?
    private var window: Int?
    public init() {}

    /// `idle`: how long nothing was touched. `window`: the one in front.
    public mutating func tick(idle: TimeInterval, window: Int?, at now: Date) {
        let new = now.addingTimeInterval(-max(0, idle))
        if let input, new.timeIntervalSince(input) >= Self.shortest { last = Break(from: input, to: new, window: self.window) }
        if input.map({ new > $0 }) ?? true { (input, self.window) = (new, window ?? self.window) }
    }
    public func isFresh(at now: Date) -> Bool { last.map { now.timeIntervalSince($0.to) < Self.longest } ?? false }
    public mutating func seen() { last = nil }
}
