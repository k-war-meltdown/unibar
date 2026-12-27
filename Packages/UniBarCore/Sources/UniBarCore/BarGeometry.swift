import CoreGraphics

/// Where the bar goes on one display. AppKit coordinates: the origin is bottom left.
public struct BarGeometry: Equatable, Sendable {
    /// The window. It reaches the screen edge, so a click at the very bottom still counts.
    public var panel: CGRect
    /// The visible bar, in the panel's own coordinates.
    public var glass: CGRect
    /// The height other windows must leave free at the bottom of the display.
    public var reserved: CGFloat

    public init(display: CGRect, height: CGFloat, sideMargin: CGFloat, bottomMargin: CGFloat) {
        panel = CGRect(x: display.minX, y: display.minY, width: display.width, height: bottomMargin + height)
        glass = CGRect(x: sideMargin, y: bottomMargin, width: display.width - 2 * sideMargin, height: height)
        reserved = bottomMargin + height + bottomMargin
    }

    /// Moves a click in the empty strip around the glass onto the nearest point of the glass.
    public func clickPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, glass.minX), glass.maxX - 1), y: min(max(point.y, glass.minY + 1), glass.maxY - 1))
    }

    /// Hit testing and release must project the screen margins onto the same button.
    /// A drag outside this display must never be projected back onto the bar.
    public func itemPoint(_ point: CGPoint) -> CGPoint? {
        guard CGRect(origin: .zero, size: panel.size).contains(point) else { return nil }
        let inner = glass.insetBy(dx: 9, dy: 5)
        return CGPoint(x: min(max(point.x, inner.minX), inner.maxX), y: min(max(point.y, inner.minY), inner.maxY))
    }
}
