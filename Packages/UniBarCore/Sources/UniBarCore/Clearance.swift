import CoreGraphics

/// Moves or shrinks a window that hangs over the bar. Nil means it is fine as it is.
/// Accessibility coordinates: the origin is top left and y grows downwards.
public enum Clearance {
    public static func fixed(window: CGRect, display: CGRect, barTop: CGFloat) -> CGRect? {
        guard display.contains(CGPoint(x: window.midX, y: window.minY)), window.maxY > barTop + 4 else { return nil }
        var new = window
        new.size.height = barTop - window.minY
        if new.height >= 200 { return new }
        new.size.height = min(window.height, barTop - display.minY)
        new.origin.y = barTop - new.height
        return new
    }
}
