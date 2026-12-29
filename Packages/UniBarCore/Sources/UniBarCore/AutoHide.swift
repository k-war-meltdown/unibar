import CoreGraphics

/// When a bar that hides itself comes and goes. It knows nothing about windows, so every rule can be tested.
/// Times are in seconds, on any clock that only runs forward.
public struct AutoHide: Equatable, Sendable {
    /// What the pointer does, as far as one bar is concerned.
    public struct Pointer: Equatable, Sendable {
        public var isAtEdge, isOverBar, isPressed: Bool
        /// Another display lies below this edge, so the pointer may only be passing through.
        public var isPassage: Bool
        public init(isAtEdge: Bool = false, isOverBar: Bool = false, isPressed: Bool = false, isPassage: Bool = false) {
            (self.isAtEdge, self.isOverBar, self.isPressed, self.isPassage) = (isAtEdge, isOverBar, isPressed, isPassage)
        }
    }

    /// The longest delay, whatever the settings file says.
    public static let longest = 5.0
    /// A selection that is dragged to the edge, or a pointer on its way to another display, should not call the bar.
    public static let careful = 0.2
    /// How often to look whether a menu is still open.
    public static let heldCheck = 0.1

    public private(set) var showDelay = 0.0
    public private(set) var hideDelay = 0.0
    public private(set) var isHidden = false
    private var atEdgeSince: Double?
    private var awaySince: Double?
    private var staysUntil = 0.0

    public init(showDelay: Double, hideDelay: Double) { setDelays(show: showDelay, hide: hideDelay) }

    public mutating func setDelays(show: Double, hide: Double) {
        func limited(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), Self.longest) : 0 }
        (showDelay, hideDelay) = (limited(show), limited(hide))
    }

    /// `isHeld`: a menu, a popover, a drag or the keyboard needs the bar. Returns when to look again, or nil when only the pointer can change something.
    public mutating func update(_ pointer: Pointer, isHeld: Bool, now: Double) -> Double? {
        if isHidden {
            guard pointer.isAtEdge else { atEdgeSince = nil; return nil }
            let since = atEdgeSince ?? now
            atEdgeSince = since
            let due = since + (pointer.isPressed || pointer.isPassage ? max(showDelay, Self.careful) : showDelay)
            guard now >= due else { return due }
            show(until: 0)
            return nil
        }
        if pointer.isOverBar || pointer.isAtEdge { awaySince = nil; return nil }
        if isHeld { awaySince = nil; return now + Self.heldCheck }
        let since = awaySince ?? now
        awaySince = since
        let due = max(since + hideDelay, staysUntil)
        guard now >= due else { return due }
        hide()
        return nil
    }

    /// For the keyboard. The bar stays at least until then, because what a shortcut opens can take a moment.
    public mutating func show(until time: Double) {
        (isHidden, atEdgeSince, awaySince, staysUntil) = (false, nil, nil, time)
    }
    public mutating func hide() { (isHidden, atEdgeSince, awaySince, staysUntil) = (true, nil, nil, 0) }

    // MARK: Places. The origin is bottom left.

    /// With `barHeight`, the whole place of the bar calls it, in every size. Without it, only the edge does.
    /// The pointer guard holds the pointer a little above the edge, so then the strip has to be higher.
    public static func isAtEdge(_ point: CGPoint, of display: CGRect, isGuarded: Bool, barHeight: CGFloat = 0) -> Bool {
        point.x >= display.minX && point.x <= display.maxX && point.y >= display.minY
            && point.y <= display.minY + max(barHeight, isGuarded ? PointerGuard.edgeStrip : 2)
    }

    public static func isPassage(_ point: CGPoint, of display: CGRect, displays: [CGRect]) -> Bool {
        displays.contains { $0.contains(CGPoint(x: point.x, y: display.minY - 1)) }
    }

    // MARK: The slide

    /// A slide that turns around halfway has a shorter way, so it takes less time. `distance` runs from 0 to 1.
    public static func duration(_ full: Double, distance: Double) -> Double {
        guard full.isFinite, full > 0 else { return 0 }
        let full = min(full, 1)
        return min(full, max(0.05, full * min(max(distance, 0), 1).squareRoot()))
    }
}
