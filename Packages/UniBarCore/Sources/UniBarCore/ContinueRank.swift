import Foundation

public enum Habit: Equatable, Sendable { case daily, weekly }

/// Why a file is in the list. The row says it in words.
public enum ContinueReason: Equatable, Sendable { case open(WindowPlace), goesWith(String), usual(Habit), recent(Date), arrived(Date, folder: String), none }

/// What is going on at the moment the launcher opens.
public struct ContinueContext: Sendable {
    public var now: Date
    public var calendar: Calendar
    public var frontApp: String?
    public var frontFile: String?
    /// The number of the window in front. The user is there already.
    public var frontWindow: Int?
    /// Files whose windows can be seen now.
    public var visible: Set<String> = []
    /// Files that are open on another desktop.
    public var elsewhere: [String: WindowPlace] = [:]
    public var pinned: [String] = []
    public var hidden: Set<String> = []
    public var exists: @Sendable (String) -> Bool = { _ in true }
    public init(now: Date, calendar: Calendar) { self.now = now; self.calendar = calendar }
}

public struct ContinueRow: Equatable, Sendable, Identifiable {
    public var path: String
    public var app: String?
    public var reason: ContinueReason
    public var isPinned = false
    public var isMissing = false
    public init(path: String, app: String?, reason: ContinueReason, isPinned: Bool = false, isMissing: Bool = false) {
        self.path = path; self.app = app; self.reason = reason; self.isPinned = isPinned; self.isMissing = isMissing
    }
    public var id: String { path }
    public var name: String { ContinueRank.name(path) }
}

/// Puts the files first that the user is most likely to need now. It only uses the history on this Mac.
public enum ContinueRank {
    private static let day: TimeInterval = 86400, hour: TimeInterval = 3600
    private static let near: TimeInterval = 30 * 60, glance: TimeInterval = 2 * 60
    /// At least this many rows are learned ones, however many files are pinned.
    private static let fewest = 3
    static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }

    public static func rows(_ history: WorkHistory, _ context: ContinueContext, limit: Int) -> [ContinueRow] {
        let byPath = Dictionary(history.files.map { ($0.path, $0) }) { first, _ in first }, front = context.frontFile.flatMap { byPath[$0] }
        let pins = context.pinned.map { path in
            ContinueRow(path: path, app: byPath[path]?.app, reason: byPath[path].map { score($0, front, context).reason } ?? .none,
                        isPinned: true, isMissing: !context.exists(path))
        }
        let out = context.visible.union(context.pinned).union(context.hidden).union(context.frontFile.map { [$0] } ?? [])
        var ranked = history.files.filter { !out.contains($0.path) && !$0.uses.isEmpty }
            .map { (file: $0, result: score($0, front, context)) }
            .sorted { ($0.result.score, $1.file.path) > ($1.result.score, $0.file.path) }
        // Whatever the habits say, the file that was just left comes first.
        func left(_ file: WorkFile) -> TimeInterval { file.uses.last.map { context.now.timeIntervalSince($0.end) } ?? .infinity }
        if let last = ranked.indices.filter({ (0..<near).contains(left(ranked[$0].file)) && context.exists(ranked[$0].file.path) })
            .min(by: { left(ranked[$0].file) < left(ranked[$1].file) }) {
            var first = ranked.remove(at: last)
            if case .open = first.result.reason {} else if let end = first.file.uses.last?.end { first.result.reason = .recent(end) }
            ranked.insert(first, at: 0)
        }
        return pins + learned(ranked, room: max(limit - pins.count, min(limit, fewest)), context)
    }

    /// Looking through many files of one folder is not work on each of them. Two show, and the others only take places that stay free.
    private static func learned(_ ranked: [(file: WorkFile, result: (score: Double, reason: ContinueReason))], room: Int,
                                _ context: ContinueContext) -> [ContinueRow] {
        var rows: [ContinueRow] = [], later: [ContinueRow] = [], looked: [String: Int] = [:]
        for (file, result) in ranked where rows.count < room {
            let isGlance = file.uses.count == 1 && file.uses[0].end.timeIntervalSince(file.uses[0].start) < glance
            let folder = file.path.split(separator: "/").dropLast().joined(separator: "/"), waits = isGlance && looked[folder, default: 0] >= 2
            guard !waits || later.count < room, context.exists(file.path) else { continue }
            let row = ContinueRow(path: file.path, app: file.app, reason: result.reason)
            if waits { later.append(row) } else { rows.append(row) }
            if isGlance { looked[folder, default: 0] += 1 }
        }
        return rows + later.prefix(room - rows.count)
    }

    /// Every remembered file whose name fits, the best match first and then the most likely one.
    public static func matches(_ query: String, in history: WorkHistory, _ context: ContinueContext, limit: Int) -> [ContinueRow] {
        let front = history.files.first { $0.path == context.frontFile }
        return history.files.filter { !context.hidden.contains($0.path) }
            .compactMap { file in SearchRank.score(name(file.path), for: query).map { (file: file, match: $0, result: score(file, front, context)) } }
            .sorted { ($0.match, -$0.result.score, $0.file.path) < ($1.match, -$1.result.score, $1.file.path) }
            .lazy.filter { context.exists($0.file.path) }.prefix(limit)
            .map { ContinueRow(path: $0.file.path, app: $0.file.app, reason: $0.result.reason, isPinned: context.pinned.contains($0.file.path)) }
    }

    // MARK: The score

    private static func score(_ file: WorkFile, _ front: WorkFile?, _ context: ContinueContext) -> (score: Double, reason: ContinueReason) {
        guard let last = file.uses.last?.end else { return (0, .none) }
        func age(_ date: Date) -> TimeInterval { max(0, context.now.timeIntervalSince(date)) }
        // Each day counts once, half as much after three days. More uses on one day add only a little.
        let days = Dictionary(grouping: file.uses) { context.calendar.startOfDay(for: $0.end) }
        var score = days.values.reduce(0.0) { sum, uses in
            sum + pow(0.5, age(uses.map(\.end).max() ?? last) / day / 3) * min(1.5, 1 + 0.1 * Double(uses.count - 1))
        }
        if let app = context.frontApp, app == file.app { score *= 1.3 }
        score += 4 * pow(0.5, age(last) / hour)
        var reason = ContinueReason.recent(last)
        if let habit = habit(file, context) { score += habit == .weekly ? 8 : 3; reason = .usual(habit) }
        if let front, front.path != file.path, let share = together(file, front, context) {
            score += 3 * share
            reason = .goesWith(name(front.path))
        }
        if let place = context.elsewhere[file.path] { score += 0.5; reason = .open(place) }
        return (score, reason)
    }

    /// How much of this file's use was at the same time as the file in front. Nil when that was less than twice or less than half.
    private static func together(_ file: WorkFile, _ front: WorkFile, _ context: ContinueContext) -> Double? {
        let shared = file.uses.filter { use in
            front.uses.contains { $0.start.timeIntervalSince(use.end) <= near && use.start.timeIntervalSince($0.end) <= near }
        }
        guard shared.count >= 2, shared.count * 2 >= file.uses.count, let last = shared.last else { return nil }
        return Double(shared.count) / Double(file.uses.count) * pow(0.5, max(0, context.now.timeIntervalSince(last.end)) / day / 14)
    }

    /// Whether work on this file usually starts at about this time, on most days or on this day of the week.
    private static func habit(_ file: WorkFile, _ context: ContinueContext) -> Habit? {
        // The same time on each of the last 28 days. The calendar knows about summer time.
        let starts = file.uses.map(\.start).filter { context.now.timeIntervalSince($0) < 29 * day }
        guard starts.count >= 3 else { return nil }
        var hits: Set<Int> = [], active = 0, uses = 0
        for back in 1...28 {
            guard let then = context.calendar.date(byAdding: .day, value: -back, to: context.now) else { continue }
            let around = starts.filter { abs($0.timeIntervalSince(then)) <= day / 2 }
            guard !around.isEmpty else { continue }
            active += 1
            uses += around.count
            if around.contains(where: { abs($0.timeIntervalSince(then)) <= hour }) { hits.insert(back) }
        }
        // A file that is used all day long is always there and not a habit of this hour.
        guard hits.count >= 3, uses < 4 * active else { return nil }
        let isOnThisWeekday = hits.contains(7) || hits.contains(14) || (hits.max() ?? 0) < 7
        if hits.count(where: { $0 <= 7 }) >= 3, isOnThisWeekday, Double(hits.count) >= 0.6 * Double(active) { return .daily }
        return hits.count(where: { $0 % 7 == 0 }) >= 3 ? .weekly : nil
    }
}
