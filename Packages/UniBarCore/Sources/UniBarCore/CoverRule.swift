import CoreGraphics

/// How the spot where a tray icon opens its window is hidden, until the window hangs above UniBar. The same for every app.
public enum CoverRule {
    /// Where the window opened last time and everywhere it could open below its icon, because it can be larger today.
    public static func area(below icon: CGRect, last: CGRect?, display: CGRect) -> CGRect {
        let usual = CopyPlace.firstCover(below: icon, display: display)
        return last.map { CopyPlace.cover(for: $0, display: display).union(usual) } ?? usual
    }

    /// The display an icon belongs to: the one it is on, or else the nearest.
    public static func display(of icon: CGRect, among displays: [CGRect]) -> Int? {
        func distance(_ display: CGRect) -> CGFloat {
            hypot(max(display.minX - icon.midX, 0, icon.midX - display.maxX), max(display.minY - icon.midY, 0, icon.midY - display.maxY))
        }
        return displays.indices.min { distance(displays[$0]) < distance(displays[$1]) }
    }

    /// Whether the cover stays while no window is in its place yet. Icons that have opened a window before get more time, because some
    /// apps are slow. Once a window is there, it always gets two seconds, however late it came.
    public static func stays(sinceClick: Double, sinceOpen: Double?, opensWindows: Bool) -> Bool {
        sinceOpen.map { $0 <= 2 } ?? (sinceClick <= (opensWindows ? 2.5 : 1.2))
    }

    /// Apps that put their window back at the top do it while they fill it. Later it is something else, such as a new page.
    public static func isJump(sinceOpen: Double) -> Bool { sinceOpen < 1.5 }

    /// How many seconds UniBar waits for the first window.
    public static func follows(opensWindows: Bool) -> Double { opensWindows ? 6 : 2.5 }

    /// How many seconds the cover stays once the window is in its place. Many apps fill their window then and jump back to the top.
    public static func hold(jumps: Bool) -> Double { jumps ? 0.9 : 0.35 }
}
