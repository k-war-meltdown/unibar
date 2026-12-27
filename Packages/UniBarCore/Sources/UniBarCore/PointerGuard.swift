import CoreGraphics

/// Decides where the pointer may go, so macOS never sees it touch the top or the bottom edge.
///
/// Top: macOS 27 shows the top bar when the pointer is within 4 points of that edge.
/// Bottom: whenever a menu closes, in any app, the Dock looks where the pointer is. At the edge it comes out at once, whatever its delay is.
/// UniBar's panel covers these points, so nothing becomes harder to click.
public struct PointerGuard: Equatable, Sendable {
    public static let depth: CGFloat = 6
    /// The strip at the bottom of a full-screen app that calls the bar. It has to reach above the held pointer.
    public static let edgeStrip: CGFloat = depth + 2

    /// `CGDisplayBounds` of every display: the origin is top left and y grows downwards.
    public var displays: [CGRect]
    /// Corners that run a macOS hot corner action. The pointer may still reach these.
    public var leftCornerOpen: Bool
    public var rightCornerOpen: Bool
    public var bottomLeftOpen: Bool
    public var bottomRightOpen: Bool

    public init(displays: [CGRect], leftCornerOpen: Bool = false, rightCornerOpen: Bool = false, bottomLeftOpen: Bool = false, bottomRightOpen: Bool = false) {
        self.displays = displays
        self.leftCornerOpen = leftCornerOpen
        self.rightCornerOpen = rightCornerOpen
        self.bottomLeftOpen = bottomLeftOpen
        self.bottomRightOpen = bottomRightOpen
    }

    /// Option is the way to the real top bar. At the bottom it opens nothing, so it would only leave a gap for the Dock.
    public func adjusted(_ point: CGPoint, optionHeld: Bool, buttonDown: Bool) -> CGPoint {
        if let held = heldAboveBottom(point) { return held }
        if optionHeld || buttonDown { return point }
        guard let display = displays.first(where: {
            point.x >= $0.minX && point.x < $0.maxX && point.y < $0.minY + Self.depth && point.y > $0.minY - 200
        }) else { return point }
        // Another display above this edge: let the pointer through, or it could never get there.
        let above = CGPoint(x: point.x, y: display.minY - 1)
        if displays.contains(where: { $0.contains(above) }) { return point }
        if leftCornerOpen && point.x < display.minX + Self.depth { return point }
        if rightCornerOpen && point.x >= display.maxX - Self.depth { return point }
        return CGPoint(x: point.x, y: display.minY + Self.depth)
    }

    /// The pointer is let through at the top only for the hot corner, not for the top bar.
    public func isOnlyForCorner(_ point: CGPoint, optionHeld: Bool) -> Bool {
        guard !optionHeld, let display = displays.first(where: { $0.contains(point) }), point.y < display.minY + Self.depth else { return false }
        return leftCornerOpen && point.x < display.minX + Self.depth || rightCornerOpen && point.x >= display.maxX - Self.depth
    }

    /// Option at the top edge is the user's way to macOS's menu bar. Below another display the pointer gets there without it.
    public func asksForTopBar(_ point: CGPoint, optionHeld: Bool) -> Bool {
        guard let display = displays.first(where: { $0.contains(point) }), point.y < display.minY + Self.depth else { return false }
        let above = CGPoint(x: point.x, y: display.minY - 1)
        return optionHeld || displays.contains { $0.contains(above) }
    }

    private func heldAboveBottom(_ point: CGPoint) -> CGPoint? {
        guard let display = displays.first(where: {
            point.x >= $0.minX && point.x < $0.maxX && point.y > $0.maxY - Self.depth && point.y < $0.maxY + 200
        }) else { return nil }
        // Another display below this edge: let the pointer through.
        let below = CGPoint(x: point.x, y: display.maxY + 1)
        if displays.contains(where: { $0.contains(below) }) { return nil }
        if bottomLeftOpen && point.x < display.minX + Self.depth { return nil }
        if bottomRightOpen && point.x >= display.maxX - Self.depth { return nil }
        return CGPoint(x: point.x, y: display.maxY - Self.depth)
    }
}
