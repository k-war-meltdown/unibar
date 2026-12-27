import CoreGraphics

/// Two snapped windows that touch keep touching when one of them is resized.
public enum SharedEdge {
    /// The neighbor's new frame, or nil when the two do not share an edge that moved.
    public static func follow(neighbor: CGRect, old: CGRect, new: CGRect, gap: CGFloat) -> CGRect? {
        func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 4 }
        let sideBySide = neighbor.minY < old.maxY && neighbor.maxY > old.minY
        let stacked = neighbor.minX < old.maxX && neighbor.maxX > old.minX
        var frame = neighbor
        if sideBySide, near(neighbor.minX, old.maxX + gap), !near(old.maxX, new.maxX) {
            frame.origin.x = new.maxX + gap
            frame.size.width = neighbor.maxX - frame.minX
        } else if sideBySide, near(neighbor.maxX, old.minX - gap), !near(old.minX, new.minX) {
            frame.size.width = new.minX - gap - neighbor.minX
        } else if stacked, near(neighbor.minY, old.maxY + gap), !near(old.maxY, new.maxY) {
            frame.origin.y = new.maxY + gap
            frame.size.height = neighbor.maxY - frame.minY
        } else if stacked, near(neighbor.maxY, old.minY - gap), !near(old.minY, new.minY) {
            frame.size.height = new.minY - gap - neighbor.minY
        } else { return nil }
        return frame.width >= 200 && frame.height >= 150 ? frame : nil
    }
}
