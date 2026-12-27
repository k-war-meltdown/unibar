import CoreGraphics

/// What to do with a window that an app opened from its tray icon.
public enum PanelRule {
    public enum Step: Equatable, Sendable { case leave, settle, move }

    /// A window of an icon hangs from the top of the display. An app can show others at the same time, such as an overlay
    /// over the whole display, and those are already where the app wants them.
    public static func hangs(_ frame: CGRect, display: CGRect) -> Bool {
        let isOverlay = frame.width > display.width * 0.9 && frame.height > display.height * 0.8
        let isTopBar = frame.width > display.width * 0.3 && frame.height <= 40
        return frame.minY < display.minY + 60 && frame.maxY > display.minY && !isOverlay && !isTopBar
    }

    /// `place` is where it belongs, `settled` the size it had when it got there, and `opened` the corner it first showed at.
    public static func step(frame: CGRect, place: CGRect, settled: CGSize?, opened: CGPoint) -> Step {
        if abs(frame.minX - place.minX) < 2, abs(frame.minY - place.minY) < 2 { return .settle }
        guard let settled, settled == frame.size else { return .move }
        // The app put it back under its icon. Anywhere else means that the user dragged it.
        return abs(frame.minX - opened.x) < 40 && abs(frame.minY - opened.y) < 8 ? .move : .leave
    }
}

extension PanelRule {
    /// With a pressed button the user may be resizing the window in its place, so it is left alone. One that is back at the top never is.
    public static func mayMove(_ frame: CGRect, display: CGRect, isPressed: Bool, hasSettled: Bool) -> Bool {
        !isPressed || !hasSettled || hangs(frame, display: display)
    }
}

/// The small pills that macOS shows in its top bar while something goes on, such as music or a timer.
public enum LivePill {
    public static let media = "com.apple.MediaRemoteUIService"
    public static let appControl = "com.apple.accessibility.AXVisualSupportAgent"

    /// The app a pill belongs to, or nil for everything that is not a pill.
    public static func owner(_ identifier: String) -> String? {
        let start = "live-activity-pill-"
        return identifier.hasPrefix(start) ? String(identifier.dropFirst(start.count)) : nil
    }

    /// The list of apps that control others is there for the user's safety, and UniBar is on it. So it is never covered.
    /// UniBar shows the real list above itself, live and complete, like the panels of the other pills.
    public static func isProtected(_ owner: String) -> Bool { owner.hasPrefix("com.apple.accessibility.") }
}

/// The ways to flip one of macOS's own switches, tried in this order until the switch has really changed.
public enum SwitchWay: Equatable, Sendable {
    case click, press, dockShortcut, stageManagerSetting

    public static func all(for name: String, hasState: Bool) -> [SwitchWay] {
        // Without a state nobody can tell whether the click worked, and a second one could do the same thing twice.
        guard hasState else { return [.click] }
        let name = name.lowercased()
        if name.contains("dock.autohide") { return [.click, .press, .dockShortcut] }
        if name.contains("stagemanager") { return [.click, .press, .stageManagerSetting] }
        return [.click, .press]
    }
}

/// Which app is in front. Right after a switch, macOS can still answer with the app before it, but its notice names the new one.
public enum FrontApp {
    public static func pick<ID: Equatable>(named: ID?, reported: ID?, own: ID, last: ID?) -> ID? {
        if let named, named != own { return named }
        if let reported, reported != own { return reported }
        return last
    }
}
