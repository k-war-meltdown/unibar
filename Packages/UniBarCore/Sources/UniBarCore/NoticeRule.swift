import CoreGraphics

/// Where macOS's notifications belong while UniBar is there: above the bar, like the windows of the icons.
/// Every place has its origin at the top left of the main display.
public enum NoticeRule {
    /// Notification Center shows widgets or their button. While it closes, they go first and the notifications half a second later.
    /// `sinceWidgets` is how many seconds ago they were seen in this window, or nil for never.
    public static func isCenter(sinceWidgets: Double?) -> Bool { sinceWidgets.map { $0 < 1 } ?? false }

    /// While Notification Center opens, its old notifications can come before its widgets. New banners come one by one, and are not known yet.
    /// So everything else waits for a moment before it moves. `age` is how many seconds ago the window came.
    public static func waits(for ids: [String], known: Set<String>, isPlaced: Bool, age: Double) -> Bool {
        !isPlaced && age < 0.4 && (ids.count > 1 || ids.contains(where: known.contains))
    }

    /// Where the window that draws the notifications has to go. nil means that it is right where it is.
    /// macOS draws them in a clear window as large as the display, so the whole window moves down until the lowest one is above the bar.
    /// `hasOther` means that the window shows more than notifications: that is Notification Center itself, and it stays at `home`.
    public static func place(window: CGRect, notices: [CGRect], hasOther: Bool, home: CGPoint, ceiling: CGFloat, floor: CGFloat) -> CGPoint? {
        var target = home
        if !hasOther {
            guard let first = notices.first else { return nil }
            let all = notices.dropFirst().reduce(first) { $0.union($1) }
            target.y = window.minY + max(floor - all.maxY, ceiling - all.minY)
        }
        return abs(target.x - window.minX) < 1 && abs(target.y - window.minY) < 1 ? nil : target
    }
}
