import Foundation

/// The magnification of the Dock: icons near the pointer grow without steps and push the others aside.
/// The spot under the pointer never moves, so a click always reaches the icon the user sees there.
public struct Lens: Equatable, Sendable {
    /// The size right under the pointer. 1.5 is half as large again.
    public var most: Double
    /// Icons grow up to this distance from the pointer, in points.
    public var reach: Double
    /// Everything left of this spot keeps its size and is only pushed aside, as one block.
    public var still: Double

    public init(most: Double, reach: Double, still: Double = -.infinity) {
        self.most = max(1, most)
        self.reach = max(1, reach)
        self.still = still
    }

    /// Where a spot of the resting row goes. `amount` runs from 0 (at rest) to 1 (fully grown).
    /// This is the area under a smooth hill (a cosine) around the pointer.
    public func move(_ x: Double, pointer: Double, amount: Double = 1) -> Double {
        if x < still { return x + move(still, pointer: pointer, amount: amount) - still }
        let distance = min(abs(x - pointer), reach)
        let grown = (distance + reach / .pi * sin(.pi * distance / reach)) / 2
        return x + (x < pointer ? -1 : 1) * (most - 1) * amount * grown
    }

    public func place(of item: ClosedRange<Double>, pointer: Double, amount: Double = 1) -> ClosedRange<Double> {
        let start = move(item.lowerBound, pointer: pointer, amount: amount)
        return start...max(start, move(item.upperBound, pointer: pointer, amount: amount))
    }

    public func scale(of item: ClosedRange<Double>, pointer: Double, amount: Double = 1) -> Double {
        let width = item.upperBound - item.lowerBound, place = place(of: item, pointer: pointer, amount: amount)
        guard width > 0 else { return 1 }
        // Icons out of reach are exactly as large as before, without the tiny errors of the sine.
        if item.upperBound <= pointer - reach || item.lowerBound >= pointer + reach { return 1 }
        return ((place.upperBound - place.lowerBound) / width * 1_000_000).rounded() / 1_000_000
    }

    /// A weaker lens for a row with less free space at its ends than this one pushes icons into.
    public func fitting(room: Double) -> Lens { Lens(most: min(most, 1 + 2 * max(0, room) / reach), reach: reach, still: still) }
}
