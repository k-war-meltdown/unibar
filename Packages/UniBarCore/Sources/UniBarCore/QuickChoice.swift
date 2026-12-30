/// Two ready answers to "what shows", for people who do not want to go through every choice.
public enum QuickChoice: String, CaseIterable, Sendable {
    case compact, everything

    private var values: UniBarSettings {
        var s = UniBarSettings()
        switch self {
        case .compact:
            s.windowButtons = .on
        case .everything:
            s.windowButtons = .whenShort            // windows, or apps when space is short
            s.closedApps = .fold
            s.recentApps = .hide
            (s.trayCount, s.singleControls, s.showLoad) = (UniBarSettings.allIcons, true, true)
        }
        return s
    }

    /// Changes only what shows. Size, style, names and the user's order stay.
    public func apply(to s: inout UniBarSettings) {
        let new = values
        (s.windowButtons, s.closedApps, s.recentApps) = (new.windowButtons, new.closedApps, new.recentApps)
        (s.showFolders, s.showTrash) = (new.showFolders, new.showTrash)
        (s.trayCount, s.singleControls, s.showLoad) = (new.trayCount, new.singleControls, new.showLoad)
    }

    /// The choice in use, or nil when the user has changed something since.
    public static func current(_ s: UniBarSettings) -> QuickChoice? {
        allCases.first { choice in
            var same = s
            choice.apply(to: &same)
            return same == s
        }
    }
}

/// Only presentation and interaction preferences belong in a setup.
public enum BarSetup: String, CaseIterable, Sendable {
    case standard = "Standard", compact = "Compact", expanded = "Expanded"

    /// A suggestion for the guide only. Applying a visual preset never changes the Dock.
    public static func suggestedMode(welcomeDone: Bool, current: BarMode, rescueReady: Bool) -> BarMode {
        guard !welcomeDone, current == .native, rescueReady else { return current }
        return .enhanced
    }

    /// Compare continuous sliders at the precision shown in Settings, without changing saved values.
    public func matches(_ value: UniBarSettings) -> Bool {
        var sample = value
        apply(to: &sample)
        let sliders: [WritableKeyPath<UniBarSettings, Double>] = [
            \.background, \.depth, \.roundness, \.hoverSmoothness, \.hoverStrength,
            \.hoverDelay, \.autoHideShowDelay, \.autoHideHideDelay, \.autoHideDuration
        ]
        for key in sliders {
            guard (sample[keyPath: key] * 100).rounded() == (value[keyPath: key] * 100).rounded() else { return false }
            sample[keyPath: key] = value[keyPath: key]
        }
        return sample == value
    }

    public func apply(to value: inout UniBarSettings) {
        let isExpanded = self == .expanded
        (isExpanded ? ReadyStyle.solid : .native).apply(to: &value)
        value.look = .automatic
        value.size = isExpanded ? .large : self == .compact ? .small : .medium
        value.tint = .none
        value.edgeToEdge = !isExpanded
        value.roundness = 0
        value.sideMargin = isExpanded ? 0 : 8
        value.bottomMargin = isExpanded ? 0 : 6
        if isExpanded {
            value.autoHide = true
            value.autoHideShowDelay = 0
            value.autoHideHideDelay = 0.29
            value.autoHideDuration = 0.2
        }
        value.hoverEffect = isExpanded ? .lift : .magnify
        value.hoverShows = .previews
        value.hoverSmoothness = isExpanded ? 1 : 0.4
        value.hoverStrength = isExpanded ? 0.394 : 0.45
        value.hoverDelay = isExpanded ? 0.3 : 0.35
        value.titles = isExpanded ? .window : .app
        value.showAppControl = !isExpanded
        (isExpanded ? QuickChoice.everything : .compact).apply(to: &value)
        value.singleControls = false
        if self == .standard { value.windowButtons = .off }
    }
}
