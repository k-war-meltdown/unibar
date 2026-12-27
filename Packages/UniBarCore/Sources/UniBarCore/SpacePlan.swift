/// The parts of the bar, from left to right.
public enum SectionID: String, CaseIterable, Codable, Sendable {
    case launcher, menus, workspaces, windows, media, tray, clock
}

/// One part of the bar as a list of widths, widest first. The index is its level: 0 is fully expanded.
public struct SectionWidths: Equatable, Sendable {
    public var id: SectionID
    public var widths: [Double]
    public init(id: SectionID, widths: [Double]) { self.id = id; self.widths = widths }
}

/// "Compact this section down to that level." The order of these steps is the user's priority list.
public struct CompactStep: Equatable, Codable, Sendable {
    public var id: SectionID
    public var level: Int
    public init(_ id: SectionID, to level: Int) { self.id = id; self.level = level }
}

/// Every state the bar can take, from fully expanded (stop 0) to most compact (last stop).
public struct SpacePlan: Equatable, Sendable {
    public static let slack = 24.0
    public let stops: [[SectionID: Int]]
    public let totals: [Double]

    public init(sections: [SectionWidths], gap: Double, steps: [CompactStep]) {
        var levels = Dictionary(uniqueKeysWithValues: sections.map { ($0.id, 0) })
        var stops = [levels]
        for step in steps {
            guard let section = sections.first(where: { $0.id == step.id }), var level = levels[step.id] else { continue }
            while level < min(step.level, section.widths.count - 1) {
                level += 1
                levels[step.id] = level
                stops.append(levels)
            }
        }
        self.stops = stops
        totals = stops.map { stop in
            let used = sections.map { $0.widths[stop[$0.id] ?? 0] }.filter { $0 > 0 }
            return used.reduce(0, +) + gap * Double(max(0, used.count - 1))
        }
    }

    public func firstStop(fitting width: Double) -> Int { totals.firstIndex { $0 <= width } ?? totals.count - 1 }

    /// Shrinks as soon as it must, grows only when there is clear room, and does nothing while `locked`.
    public func next(from current: Int?, width: Double, locked: Bool = false) -> Int {
        guard let current, totals.indices.contains(current) else { return firstStop(fitting: width) }
        if locked { return current }
        if totals[current] > width { return firstStop(fitting: width) }
        return min(current, firstStop(fitting: width - Self.slack))
    }

    /// Widths when items fold into a "more" button from the end. The first fold takes two, because the button needs a place.
    public static func folding(_ items: [Double], keep: Int, more: Double) -> [Double] {
        let all = items.reduce(0, +)
        guard items.count - 2 >= keep else { return [all] }
        return [all] + stride(from: items.count - 2, through: keep, by: -1).map { items.prefix($0).reduce(0, +) + more }
    }
}
