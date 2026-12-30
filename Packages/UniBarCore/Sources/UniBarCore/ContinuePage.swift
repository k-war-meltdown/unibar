import Foundation

/// Where a window is.
public struct WindowPlace: Hashable, Sendable {
    /// macOS's number for the desktop or the full-screen app. It is good until the next restart, so it is never saved.
    public var space: Int
    public var display: UInt32
    /// The number the user sees, counted from 1. Nil for a full-screen app.
    public var desktop: Int?
    public init(space: Int, display: UInt32, desktop: Int?) { self.space = space; self.display = display; self.desktop = desktop }
}

/// A window as the launcher shows it, on this desktop or on another one.
public struct OtherWindow: Equatable, Sendable, Identifiable {
    public var id: Int
    public var title: String
    public var app: String
    public var place: WindowPlace
    public var file: String?
    /// More than 1 when several windows without a title share this line.
    public var count = 1
    /// The bundle ID of its app.
    public var appID: String?
    /// It is on a desktop that shows now.
    public var isHere = false
    public var isMinimized = false
    /// When it was in front last, as far as UniBar has seen it.
    public var last: Date?
    public init(id: Int, title: String, app: String, place: WindowPlace, file: String?) {
        self.id = id; self.title = title; self.app = app; self.place = place; self.file = file
    }
}

public enum OtherWindows {
    /// Use current window rows first and the off-screen scan second. During a switch the
    /// same window may still be in both snapshots, or its old desktop may be showing now.
    public static func byDesktop(_ windows: [OtherWindow], memberships: [Int: [Int]],
                                 places: [Int: WindowPlace], showing: Set<Int>) -> [Int: [OtherWindow]] {
        var result: [Int: [OtherWindow]] = [:]
        var seen = Set<Int>()
        for window in windows where seen.insert(window.id).inserted {
            let spaces = memberships[window.id] ?? []
            let homes = desktops(spaces: spaces, showing: showing, isHere: window.isHere)
            for space in Set(homes) {
                guard let place = places[space] else { continue }
                var row = window
                row.place = place
                result[space, default: []].append(row)
            }
        }
        return result
    }

    /// The desktops where the user can find a window. `isHere` means that it shows now, or is minimized on a desktop that shows.
    /// macOS also lists helper windows that show nowhere. They belong to a desktop that shows, often to every one, but are not here.
    public static func desktops(spaces: [Int], showing: Set<Int>, isHere: Bool) -> [Int] {
        isHere || showing.isDisjoint(with: spaces) ? spaces : []
    }

    public static func isElsewhere(spaces: [Int], showing: Set<Int>, isOnScreen: Bool, isAppHidden: Bool) -> Bool {
        !isOnScreen && !isAppHidden && !desktops(spaces: spaces, showing: showing, isHere: false).isEmpty
    }

    /// The last used window first. A window whose file is listed already is left out.
    public static func rows(_ windows: [OtherWindow], recent: [Int], shownFiles: Set<String>, limit: Int, groupUntitled: Bool = true) -> [OtherWindow] {
        let place = Dictionary(recent.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        let sorted = windows.filter { $0.file.map { !shownFiles.contains($0) } ?? true }
            .sorted { (place[$0.id] ?? .max, $0.place.desktop ?? .max, $0.id) < (place[$1.id] ?? .max, $1.place.desktop ?? .max, $1.id) }
        var rows: [OtherWindow] = []
        for var window in sorted {
            window.title = WindowName.clean(window.title, app: window.app)
            if window.title.isEmpty {
                window.title = window.app
                if groupUntitled, let i = rows.firstIndex(where: { $0.title == window.app && $0.app == window.app && $0.place == window.place }) {
                    rows[i].count += 1
                    continue
                }
            }
            rows.append(window)
        }
        return Array(rows.prefix(limit))
    }
}

/// How a switch to another desktop ended. Every way out reports one of these, so nobody waits forever.
public enum DesktopArrival: Equatable, Sendable {
    case arrived, alreadyThere, failed(String), cancelled
    public enum Next: Equatable, Sendable { case focus, bringAppForward, explain(String), nothing }
    public func next(windowFound: Bool) -> Next {
        switch self {
        case .arrived, .alreadyThere: windowFound ? .focus : .bringAppForward
        case .failed(let reason): .explain(reason)
        case .cancelled: .nothing
        }
    }
}

/// What the page shows. There is always an explanation, never an empty space.
public enum ContinueState: Equatable, Sendable {
    case off, needsPermission, learning, ready
    public static func of(isOn: Bool, isPermitted: Bool, files: Int, windows: Int) -> ContinueState {
        if !isOn { return .off }
        if !isPermitted { return .needsPermission }
        return files + windows == 0 ? .learning : .ready
    }
}

/// The selected row is remembered by its name and not by its number, so a list that changes does not move the selection.
public enum RowSelection {
    /// Allow a little hand movement while waiting on a file, but ignore travel toward the footer.
    public static func settled(from start: CGPoint, to end: CGPoint) -> Bool {
        let dx = end.x - start.x, dy = end.y - start.y
        return dx * dx + dy * dy <= 16
    }

    public static func move(_ id: String?, by step: Int, in rows: [String]) -> String? {
        guard let id, let i = rows.firstIndex(of: id) else { return rows.first }
        return rows[min(max(i + step, 0), rows.count - 1)]
    }
    /// Search results can still change while the user types. The best match stays selected until the user chooses another row.
    public static func shown(_ id: String?, hasChosen: Bool, was: [String], now: [String]) -> String? {
        hasChosen ? kept(id, was: was, now: now) ?? now.first : now.first
    }
    public static func kept(_ id: String?, was: [String], now: [String]) -> String? {
        guard let id, !now.contains(id) else { return id }
        guard !now.isEmpty else { return nil }
        return now[min(was.firstIndex(of: id) ?? 0, now.count - 1)]
    }
}

public enum SearchGroup: Int, Hashable, Sendable {
    case steps, switches, apps, windows, files, closed, commands
    /// The group with the best match first, so Return opens the best match. `best` has each group's lowest `SearchRank`.
    public static func order(_ best: [SearchGroup: Int]) -> [SearchGroup] {
        best.sorted { ($0.value, $0.key.rawValue) < ($1.value, $1.key.rawValue) }.map(\.key)
    }
}

public enum LauncherScope: String, CaseIterable, Sendable {
    case all = "All", apps = "Apps", windows = "Windows", files = "Files", actions = "Actions"

    /// Dedicated tabs can show a longer list without pushing other groups out of sight.
    public func limit(for group: SearchGroup) -> Int {
        guard includes(group) else { return 0 }
        if self != .all { return 100 }
        switch group {
        case .apps: return 12
        case .windows, .files: return 6
        case .closed: return 3
        case .commands: return 8
        case .steps, .switches: return 100
        }
    }

    public func includes(_ group: SearchGroup) -> Bool {
        switch self {
        case .all: true
        case .apps: group == .apps
        case .windows: group == .windows || group == .closed
        case .files: group == .files
        case .actions: group == .steps || group == .commands || group == .switches
        }
    }
}
