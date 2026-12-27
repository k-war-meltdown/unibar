import AppKit
import SwiftUI
import UniBarCore

/// Every size UniBar uses. These are UniBar's own choices; fonts and colors come from macOS. See docs/design-tokens.md.
struct Metrics: Equatable {
    var size: BarSize = .medium
    var roundness = 0.72
    /// The bar hides the wallpaper completely.
    var isSolid = false

    private func pick<T>(_ small: T, _ medium: T, _ large: T) -> T {
        switch size { case .small: small; case .medium: medium; case .large: large }
    }
    /// Icons have sizes that macOS has a sharp version of, see `IconRule`.
    var appIcon: CGFloat { IconRule.app(size) }
    var trayIcon: CGFloat { IconRule.small(size) }
    var barHeight: CGFloat { BarStyle.height(size) }
    /// UniBar's own symbols: between the small icons and the menus, and between the apps. All have the medium weight.
    var symbol: CGFloat { pick(12, 14, 16) }
    var appSymbol: CGFloat { (appIcon * 0.6).rounded() }
    var launcherSymbol: CGFloat { symbol + 2 }
    var badge: (text: CGFloat, height: CGFloat) { pick((9, 13), (10, 15), (12, 18)) }
    var corner: CGFloat { BarStyle.corner(roundness: roundness, height: barHeight) }
    /// The shape behind an app. Text and small icons have a lower one.
    var appShade: (height: Double, corner: Double, inset: Double) { BarStyle.appShade(size) }
    var smallShade: (height: Double, corner: Double, inset: Double) { pick((24, 7, 1), (28, 9, 1), (36, 11, 1)) }
    func shape(isApp: Bool) -> (height: Double, corner: Double, inset: Double) { isApp ? appShade : smallShade }
    /// Space alone stands between the parts of the bar, and between open, closed and recent apps.
    var gap: CGFloat { pick(8, 10, 14) }
    static let groupGap: CGFloat = 12
    /// Without a name, the shape behind an app is a square.
    var appButton: CGFloat { appShade.height + 2 * appShade.inset }
    var trayButton: CGFloat { trayIcon + 10 }
    var itemHeight: CGFloat { barHeight - 8 }
    /// The mark of an open app without a name, in the middle between the icon and the lower edge of its shape.
    static let dot: CGFloat = 4
    var dotBottom: CGFloat { ((2 * itemHeight - appIcon - appShade.height) / 4 - Self.dot / 2).rounded() }
    /// The desktops. The one in use is longer.
    var desktopDot: CGFloat { pick(5, 6, 7) }
    func desktopWidth(isCurrent: Bool) -> CGFloat { isCurrent ? pick(13, 16, 19) : desktopDot }
    static let desktopGap: CGFloat = 6
    /// The apps on a desktop, in the smallest sizes of macOS.
    var desktopIcon: CGFloat { pick(16, 16, 18) }
    func desktopWidth(icons: Int) -> CGFloat { CGFloat(icons) * desktopIcon + CGFloat(icons - 1) * 3 + 2 * desktopSide }
    var desktopSide: CGFloat { pick(5, 6, 8) }
    var windowWide: CGFloat { pick(150, 180, 210) }
    var windowShort: CGFloat { pick(96, 110, 130) }

    // Popovers. What lies inside a round corner has a corner of its own that runs beside it.
    static let popoverCorner: CGFloat = 20, popoverPadding: CGFloat = 10
    static let rowCorner = popoverCorner - popoverPadding
    static let rowHeight: CGFloat = 32, tallRow: CGFloat = 34, rowSide: CGFloat = 8, rowSymbol: CGFloat = 24
    /// Between two groups of a popover.
    static let popoverGap: CGFloat = 8
    static let narrow: CGFloat = 260, normal: CGFloat = 300, wide: CGFloat = 440

    static var font: NSFont { .menuBarFont(ofSize: 0) }
    /// The app in front and the time.
    static var strongFont: NSFont { .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .semibold) }
    /// Every digit is equally wide, so a clock or a temperature never moves its neighbors.
    static var digitFont: NSFont { .monospacedDigitSystemFont(ofSize: font.pointSize, weight: .regular) }

    /// The bar measures the same few texts again and again, so the results are kept.
    @MainActor private static var known: [String: CGFloat] = [:]
    @MainActor static func width(_ text: String, strong: Bool = false) -> CGFloat {
        let text = StableText.measured(text), key = strong ? "b" + text : "r" + text
        if let width = known[key] { return width }
        let width = (text as NSString).size(withAttributes: [.font: strong ? strongFont : digitFont]).width.rounded(.up)
        if known.count > 400 { known = [:] }
        known[key] = width
        return width
    }
}

extension Animation {
    /// The one movement UniBar uses inside the bar. The distances are short, so like in the Dock it stays smooth with
    /// "Reduce motion", only quicker and without any bounce.
    @MainActor static var bar: Animation { isStill ? .linear(duration: 0.08) : .smooth(duration: 0.24) }
    /// The shade behind an item under the pointer.
    static var hover: Animation { .easeOut(duration: 0.12) }
    /// A button that gives way under the pointer.
    static var press: Animation { .snappy(duration: 0.16) }
    @MainActor private static var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}
