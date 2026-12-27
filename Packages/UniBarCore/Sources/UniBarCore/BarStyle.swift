/// What the bar is made of.
public enum BarGlass: String, Codable, CaseIterable, Sendable { case frosted, clear, plain }
public enum BarTint: String, Codable, CaseIterable, Sendable { case none, accent }

/// Turns the simple sliders of the settings into the light, shade and color of the bar.
public enum BarStyle {
    private static func limited(_ value: Double) -> Double { min(max(value, 0), 1) }

    /// How much of the background color lies over the glass.
    public static func fill(background: Double) -> Double { limited(background) }

    /// The same with a lower limit where it is needed: a bar without glass would be see-through, and text in popovers must stay readable.
    public static func fill(background: Double, material: BarGlass, isPopover: Bool) -> Double {
        let least = switch material {
        case .plain: 0.55
        case .clear: isPopover ? 0.55 : 0
        case .frosted: isPopover ? 0.42 : 0.3
        }
        return max(limited(background), least)
    }

    /// Nothing of the wallpaper is left, so a white shape would not show on a light bar.
    public static func isSolid(background: Double, material: BarGlass) -> Bool { fill(background: background, material: material, isPopover: false) >= 0.5 }

    public static func height(_ size: BarSize) -> Double {
        switch size { case .small: 36; case .medium: 44; case .large: 56 }
    }

    /// The shape behind an app. It is the same in every bar: rounded, and with some space on all sides.
    public static func appShade(_ size: BarSize) -> (height: Double, corner: Double, inset: Double) {
        switch size { case .small: (28, 8, 2); case .medium: (34, 10, 3); case .large: (44, 12, 4) }
    }

    /// White or black, laid thinly over the sheet. `onSolid`: the bar itself is as good as white or black.
    public static func shade(_ state: ItemState, isDark: Bool, onSolid: Bool) -> Shade {
        // A white shape lifts the app out of a light sheet, but nobody would see it on a white bar.
        let isWhite = isDark || state == .front && !onSolid
        let opacity = switch state {
        case .rest: 0.0
        case .hover: isDark ? 0.08 : 0.055
        case .front: isDark ? 0.14 : isWhite ? 0.62 : 0.08
        case .open: isDark ? 0.2 : 0.1
        }
        return Shade(isWhite: isWhite, opacity: opacity)
    }

    /// Names of apps that are not in front, and the date beside the time.
    public static let quiet = 0.72

    /// An open app is known by its name. Without one it gets a small gray dot.
    public static func marksOpen(hasName: Bool) -> Bool { !hasName }

    /// The bright upper edge, the gloss on the upper half and the shade at the lower edge.
    public static func light(depth: Double) -> (edge: Double, gloss: Double, shade: Double) {
        let depth = limited(depth)
        return (depth * 0.45, depth * depth * 0.16, depth * 0.28)
    }

    public static func corner(roundness: Double, height: Double) -> Double { (limited(roundness) * height / 2).rounded() }

    /// The corner of something inside, so that both curves run side by side.
    public static func inner(corner: Double, inset: Double) -> Double { corner > inset ? max(corner - inset, 3) : corner }
}

/// How a button of the bar looks at this moment. An open menu or popover and a pressed button look the same.
public enum ItemState: Sendable { case rest, hover, front, open }
public struct Shade: Equatable, Sendable { public var isWhite: Bool; public var opacity: Double }

/// Styles to choose with one click. The sliders go on from there.
public enum ReadyStyle: String, CaseIterable, Sendable {
    case native, clear, deep, flat, solid

    private var values: (material: BarGlass, background: Double, depth: Double) {
        switch self {
        case .native: (.frosted, 0, 0)
        case .clear: (.clear, 0, 0)
        case .deep: (.frosted, 0.2, 1)
        case .flat: (.frosted, 0.65, 0)
        case .solid: (.plain, 1, 0.2)
        }
    }
    public func apply(to settings: inout UniBarSettings) {
        (settings.material, settings.background, settings.depth) = values
    }
    public func matches(_ settings: UniBarSettings) -> Bool { (settings.material, settings.background, settings.depth) == values }
}
