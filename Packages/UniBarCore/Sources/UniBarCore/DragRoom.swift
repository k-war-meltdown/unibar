/// Dragging along the bar: the others make room at once, and the item lands exactly in the gap.
/// `middles` are the places of all items at the start of the drag, because they move while it goes on.
public enum DragRoom {
    /// How far a neighbor moves aside.
    public static func shift(of middle: Double, from start: Double, pointer: Double, width: Double) -> Double {
        if middle > start, pointer > middle { return -width }
        if middle < start, pointer < middle { return width }
        return 0
    }

    /// The new order. Items without a place cannot be seen now, and stay where they are.
    public static func order(_ ids: [String], moving id: String, pointer: Double, middles: [String: Double]) -> [String] {
        guard let start = middles[id], ids.contains(id) else { return ids }
        let seen = ids.filter { $0 != id && middles[$0] != nil }
        let passed = seen.filter { shift(of: middles[$0] ?? 0, from: start, pointer: pointer, width: 1) != 0 }
        guard !passed.isEmpty else { return ids }
        var new = ids.filter { $0 != id }
        if pointer > start, let last = passed.max(by: { middles[$0] ?? 0 < middles[$1] ?? 0 }), let place = new.firstIndex(of: last) {
            new.insert(id, at: place + 1)
        } else if let first = passed.min(by: { middles[$0] ?? 0 < middles[$1] ?? 0 }), let place = new.firstIndex(of: first) {
            new.insert(id, at: place)
        }
        return new
    }
}

/// Which menu bar icons stand in the bar: the first ones of the user's own order. The rest is under More Icons.
public enum IconPlaces {
    public static func shown(_ ids: [String], count: Int) -> [String] { Array(ids.prefix(max(0, count))) }
    public static func bringForward(_ id: String, in ids: [String]) -> [String] { [id] + ids.filter { $0 != id } }
}
