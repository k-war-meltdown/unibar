import Foundation

/// A file that came into Downloads or into the folder for screenshots, with the time macOS noted for that.
/// The file's own dates do not help: apps can write anything there.
public struct ArrivedFile: Equatable, Sendable {
    public var path: String
    public var added: Date
    public var isFolder: Bool
    public init(path: String, added: Date, isFolder: Bool = false) { self.path = path; self.added = added; self.isFolder = isFolder }
}

/// New files the user has not worked on yet.
public enum Arrivals {
    private static let longest: TimeInterval = 86400
    /// What browsers call a file they are still writing.
    private static let unfinished: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "tmp"]

    public static func isFinished(_ path: String) -> Bool {
        let name = ContinueRank.name(path)
        return !name.hasPrefix(".") && !unfinished.contains(name.split(separator: ".").last?.lowercased() ?? "")
    }

    /// The newest first. A file that was worked on since it came belongs to the recent work and not here.
    public static func rows(_ files: [ArrivedFile], _ history: WorkHistory, _ context: ContinueContext, shown: Set<String>, limit: Int) -> [ContinueRow] {
        let used = Dictionary(history.files.map { ($0.path, $0.uses.last?.end ?? .distantPast) }) { first, _ in first }
        let out = shown.union(context.pinned).union(context.hidden).union(context.visible)
        return files.filter { file in
            let age = context.now.timeIntervalSince(file.added)
            return (-60...longest).contains(age) && isFinished(file.path) && !out.contains(file.path) && context.exists(file.path)
                && used[file.path] ?? .distantPast < file.added
        }
        .sorted { ($0.added, $1.path) > ($1.added, $0.path) }
        .prefix(limit).map(row)
    }

    /// Adds new files and pinned ones that were never opened to those already found by name. `known` stays in front of equally good matches.
    public static func matches(_ query: String, _ files: [ArrivedFile], _ known: [ContinueRow], _ context: ContinueContext, limit: Int) -> [ContinueRow] {
        var paths = Set(known.map(\.path)).union(context.hidden), rows = known
        func add(_ row: ContinueRow) {
            guard context.exists(row.path), paths.insert(row.path).inserted else { return }
            rows.append(row)
        }
        for file in files.sorted(by: { $0.added > $1.added }) where isFinished(file.path) { add(row(file)) }
        for path in context.pinned { add(ContinueRow(path: path, app: nil, reason: .none)) }
        let pinned = Set(context.pinned)
        for i in rows.indices { rows[i].isPinned = pinned.contains(rows[i].path) }
        let scored = rows.enumerated().compactMap { place, row in SearchRank.score(row.name, for: query).map { (row: row, score: $0, place: place) } }
        return scored.sorted { ($0.score, $0.place) < ($1.score, $1.place) }.prefix(limit).map(\.row)
    }

    private static func row(_ file: ArrivedFile) -> ContinueRow {
        let folder = file.path.split(separator: "/").dropLast().last.map(String.init) ?? ""
        return ContinueRow(path: file.path, app: nil, reason: .arrived(file.added, folder: folder))
    }
}

extension UniBarSettings {
    public var readsArrivals: Bool { showContinue && showArrivals && arrivalsAllowed }
    /// The launcher offers the group once, before macOS asks about the folders.
    public var asksForArrivals: Bool { showContinue && showArrivals && !arrivalsAllowed }
}
