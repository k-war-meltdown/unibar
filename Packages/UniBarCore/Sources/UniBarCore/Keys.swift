import CoreGraphics
import Foundation

public enum ArrowKey: Sendable { case up, down, left, right }

/// Left and right between the menus of the bar, as in the menu bar of macOS.
public enum MenuStep {
    /// The menu to open next, or nil when macOS uses the key itself. `opensSubmenu`: the marked line has a submenu that is still closed.
    public static func next(_ key: ArrowKey, from index: Int, of count: Int, opensSubmenu: Bool, isInSubmenu: Bool) -> Int? {
        guard count > 1 else { return nil }
        switch key {
        case .right: return opensSubmenu ? nil : (index + 1) % count
        case .left: return isInSubmenu ? nil : (index + count - 1) % count
        case .up, .down: return nil
        }
    }
}

/// The arrow keys in a popover. Rows lie below each other, and tiles can stand side by side.
public enum KeyRows {
    /// Tab visits every tile in reading order, including neighbors in the same row.
    public static func tab<ID: Equatable>(_ id: ID?, backward: Bool, in items: [(ID, CGRect)]) -> ID? {
        let ordered = readingOrder(items)
        guard let id, let index = ordered.firstIndex(where: { $0.0 == id }) else { return backward ? ordered.last?.0 : ordered.first?.0 }
        return ordered[(index + ordered.count + (backward ? -1 : 1)) % ordered.count].0
    }

    private static func readingOrder<ID>(_ items: [(ID, CGRect)]) -> [(ID, CGRect)] {
        var sorted = items.sorted { $0.1.midY < $1.1.midY }
        var start = 0
        while start < sorted.count {
            var end = start + 1
            while end < sorted.count, sorted[end].1.midY - sorted[start].1.midY < 4 { end += 1 }
            sorted[start..<end].sort { $0.1.minX < $1.1.minX }
            start = end
        }
        return sorted
    }

    /// `items` in any order, with the origin at the top left. Nil: nothing stands on that side, so the marked row may use the key.
    public static func next<ID: Equatable>(_ id: ID?, _ key: ArrowKey, in items: [(ID, CGRect)]) -> ID? {
        let sorted = readingOrder(items)
        guard let id, let now = sorted.first(where: { $0.0 == id })?.1 else { return key == .up ? sorted.last?.0 : sorted.first?.0 }
        func isBeside(_ other: CGRect) -> Bool { abs(other.midY - now.midY) < 4 }
        switch key {
        case .left: return sorted.last { isBeside($0.1) && $0.1.minX < now.minX - 1 }?.0
        case .right: return sorted.first { isBeside($0.1) && $0.1.minX > now.minX + 1 }?.0
        case .up, .down:
            let isDown = key == .down
            let others = sorted.filter { !isBeside($0.1) && ($0.1.midY > now.midY) == isDown }
            guard let line = isDown ? others.first : others.last else { return id }
            // Of several tiles in that line the one closest to this one.
            return others.filter { abs($0.1.midY - line.1.midY) < 4 }.min { abs($0.1.minX - now.minX) < abs($1.1.minX - now.minX) }?.0
        }
    }
}

/// Finds a file while its name is typed, as in Finder.
public struct TypeSelect: Sendable {
    private var text = ""
    private var last = -Double.infinity
    public init() {}

    /// Letters that follow each other within a second belong together.
    public mutating func add(_ letters: String, at time: Double) -> String {
        text = time - last < 1 ? text + letters : letters
        last = time
        return text
    }
    public static func index(of typed: String, in names: [String]) -> Int? {
        guard !typed.isEmpty else { return nil }
        return names.firstIndex { $0.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
    }
}
