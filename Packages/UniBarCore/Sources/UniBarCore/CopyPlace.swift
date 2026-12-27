import CoreGraphics

/// Where the pieces of a live copy go. The origin is the top left of the main display.
public enum CopyPlace {
    /// The part of the display to cover, so the real window and its shadow cannot be seen.
    /// The top 24 points stay free: macOS shows its privacy dots there.
    public static func cover(for real: CGRect, display: CGRect) -> CGRect {
        let top = max(real.minY - 30, display.minY + 24), left = max(real.minX - 40, display.minX)
        let right = min(real.maxX + 40, display.maxX), bottom = min(real.maxY + 50, display.maxY)
        return CGRect(x: left, y: top, width: max(0, right - left), height: max(0, bottom - top)).integral
    }

    /// For an icon that is opened for the first time: where nearly every tray window fits, below the icon.
    public static func firstCover(below icon: CGRect, display: CGRect) -> CGRect {
        let size = CGSize(width: min(1000, display.width), height: min(800, display.height * 0.75))
        let left = min(max(icon.midX - size.width / 2, display.minX), display.maxX - size.width)
        return CGRect(x: left, y: display.minY + 24, width: size.width, height: size.height - 24).integral
    }

    /// macOS gives menus an invisible border as wide as their shadow, so their windows start above the display.
    /// What can be seen of them starts right below the top bar.
    public static func border(of real: CGRect, display: CGRect) -> CGFloat {
        real.minY < display.minY ? min(display.minY + 31 - real.minY, min(real.width, real.height) / 2 - 10) : 0
    }

    /// The part of a window that can be seen. Some windows are much larger than what they show. `content` is the part of a picture
    /// of the window, scaled to `grid` by `grid`, that is not empty.
    public static func visible(frame: CGRect, content: CGRect?, grid: CGFloat) -> CGRect {
        guard let content, content.width < grid - 4 || content.height < grid - 4 else { return frame }
        let x = frame.width / grid, y = frame.height / grid
        return CGRect(x: frame.minX + content.minX * x, y: frame.minY + content.minY * y, width: content.width * x, height: content.height * y).integral
            .intersection(frame)
    }

    /// A second window, such as a menu inside the panel, keeps its place next to the first one.
    public static func child(real: CGRect, parentReal: CGRect, parentCopy: CGRect, display: CGRect) -> CGRect {
        var frame = real.offsetBy(dx: parentCopy.minX - parentReal.minX, dy: parentCopy.minY - parentReal.minY)
        frame.origin.x = max(display.minX + 8, min(frame.minX, display.maxX - 8 - frame.width))
        frame.origin.y = max(display.minY + 8, min(frame.minY, display.maxY - 8 - frame.height))
        return frame
    }
}

/// Finds what a click in a panel is meant for.
public enum PanelHit {
    /// The smallest control under the point, or else the nearest one within 6 points.
    public static func index(at point: CGPoint, in controls: [CGRect]) -> Int? {
        func area(_ i: Int) -> CGFloat { controls[i].width * controls[i].height }
        return controls.indices.filter { controls[$0].contains(point) }.min { area($0) < area($1) }
            ?? controls.indices.filter { controls[$0].insetBy(dx: -6, dy: -6).contains(point) }.min { area($0) < area($1) }
    }
    /// The value of a slider at this place.
    public static func value(at x: CGFloat, in slider: CGRect, from low: Double, to high: Double) -> Double {
        low + (high - low) * Double(min(max((x - slider.minX) / max(slider.width, 1), 0), 1))
    }
}
