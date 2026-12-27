import CoreGraphics

/// Turns a point on a live copy into the same point on the real window. Both have their origin at the top left.
public struct CopyMap: Equatable, Sendable {
    public var copy: CGRect
    public var real: CGRect
    public init(copy: CGRect, real: CGRect) { self.copy = copy; self.real = real }

    /// Nil outside the copy.
    public func realPoint(_ point: CGPoint) -> CGPoint? {
        guard copy.contains(point), copy.width > 0, copy.height > 0 else { return nil }
        return CGPoint(x: real.minX + (point.x - copy.minX) * real.width / copy.width,
                       y: real.minY + (point.y - copy.minY) * real.height / copy.height)
    }
}
