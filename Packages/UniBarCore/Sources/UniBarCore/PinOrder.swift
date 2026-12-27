/// Where a pinned app goes when it is dragged. The bar shows open apps first and can hide closed ones, so the order the user sees
/// is not the order of the pins.
public enum PinOrder {
    /// How many places it moves in the list of pins. `middles` holds the pinned apps next to it that the user can see: the open ones
    /// for an open app, the closed ones for a closed app. A drag that passes none of them changes nothing.
    public static func steps(moving id: String, in pins: [String], pointer: Double, middles: [String: Double]) -> Int {
        guard let from = pins.firstIndex(of: id) else { return 0 }
        let others = pins.filter { $0 != id }          // everything from `from` on stood after it
        if let last = others.indices.last(where: { $0 >= from && middles[others[$0]].map { $0 < pointer } == true }) { return last + 1 - from }
        if let first = others.indices.first(where: { $0 < from && middles[others[$0]].map { $0 > pointer } == true }) { return first - from }
        return 0
    }
}
