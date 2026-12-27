import Foundation

/// A window that was closed. Without its file only its app can be opened again.
public struct ClosedWindow: Codable, Equatable, Sendable, Identifiable {
    public var title: String
    /// The bundle ID, and the name to show.
    public var app: String
    public var name: String
    public var last: Date
    public var id: String { "\(app)/\(title)" }
    public init(title: String, app: String, name: String, last: Date) { self.title = title; self.app = app; self.name = name; self.last = last }
}

/// Something that is not open now.
public enum ClosedRow: Equatable, Sendable, Identifiable {
    case file(ContinueRow), window(ClosedWindow)
    public var id: String {
        switch self { case .file(let row): "file-" + row.path; case .window(let window): "closed-" + window.id }
    }
}

/// The groups of the launcher page. Nothing shows twice.
public struct WorkPage: Equatable, Sendable {
    public var open: [OtherWindow] = []
    public var pinned: [ContinueRow] = []
    public var closed: [ClosedRow] = []
    public var new: [ContinueRow] = []
    /// Each group gets this many places if it has something to show.
    private static let fewest = 3

    /// `windows` are all windows, here and elsewhere.
    public static func make(_ history: WorkHistory, _ context: ContinueContext, new arrived: [ArrivedFile], windows: [OtherWindow],
                            recent: [Int], room: Int) -> WorkPage {
        var page = WorkPage(), context = context
        page.pinned = ContinueRank.rows(history, context, limit: context.pinned.count).filter(\.isPinned)
        let open = OtherWindows.rows(windows.filter { $0.id != context.frontWindow }, recent: recent, shownFiles: Set(context.pinned), limit: room)
        // A file that is open somewhere is there as a window.
        let openFiles = Set(windows.compactMap(\.file)).union(context.elsewhere.keys)
        context.visible.formUnion(openFiles)
        let files = ContinueRank.rows(history, context, limit: context.pinned.count + room).filter { !$0.isPinned }
        let shown = Set(files.map(\.path)).union(openFiles)
        let new = Arrivals.rows(arrived, history, context, shown: shown, limit: room)
        let openIDs = Set(windows.compactMap { window in window.appID.map { "\($0)/\(WindowName.clean(window.title, app: window.app))" } })
        let closed = merged(files, history.recentWindows(at: context.now).filter { !openIDs.contains($0.id) }, history)
        let places = places([open.count, closed.count, new.count], room: room)
        page.open = Array(open.prefix(places[0]))
        page.closed = Array(closed.prefix(places[1]))
        page.new = Array(new.prefix(places[2]))
        return page
    }

    /// Every group first gets what it needs most, and then the first ones take what stays free.
    static func places(_ wanted: [Int], room: Int) -> [Int] {
        var places = wanted.map { min($0, fewest) }
        for i in wanted.indices { places[i] += min(wanted[i] - places[i], max(0, room - places.reduce(0, +))) }
        return places
    }

    /// Files keep their order, because habits decide it. A window comes before the first file that was used earlier.
    private static func merged(_ files: [ContinueRow], _ windows: [ClosedWindow], _ history: WorkHistory) -> [ClosedRow] {
        let last = Dictionary(history.files.map { ($0.path, $0.uses.last?.end ?? .distantPast) }) { first, _ in first }
        var rest = windows.sorted { ($0.last, $1.id) > ($1.last, $0.id) }[...], rows: [ClosedRow] = []
        for file in files {
            while let window = rest.first, window.last > last[file.path] ?? .distantPast { rows.append(.window(window)); rest = rest.dropFirst() }
            rows.append(.file(file))
        }
        return rows + rest.map(ClosedRow.window)
    }
}

/// The window switcher: windows here first, then the ones on other desktops. The numbers count through both groups.
public struct SwitchGrid: Equatable, Sendable {
    public let here: Int
    public let others: Int
    public let columns: Int
    public init(here: Int, others: Int, columns: Int) { self.here = here; self.others = others; self.columns = max(columns, 1) }

    public var isOneRow: Bool { here + others <= columns }
    /// The cards in lines. A line never mixes both groups, unless everything fits into one.
    public var rows: [[Int]] {
        if isOneRow { return here + others == 0 ? [] : [Array(0..<here + others)] }
        return lines(0..<here) + lines(here..<here + others)
    }
    private func lines(_ range: Range<Int>) -> [[Int]] {
        stride(from: range.lowerBound, to: range.upperBound, by: columns).map { Array($0..<min($0 + columns, range.upperBound)) }
    }

    /// The window before this one, and never one on another desktop.
    public func start(isFirstActive: Bool) -> Int { isFirstActive && here > 1 ? 1 : 0 }
    /// Whether a quick tap, without the switcher showing, may go there.
    public func mayTap(_ index: Int) -> Bool { index < here }

    /// One line up or down, as near as possible to the same column.
    public func move(_ index: Int, by step: Int) -> Int {
        let rows = rows
        guard let line = rows.firstIndex(where: { $0.contains(index) }), let column = rows[line].firstIndex(of: index),
              rows.indices.contains(line + step) else { return index }
        return rows[line + step][min(column, rows[line + step].count - 1)]
    }
}
