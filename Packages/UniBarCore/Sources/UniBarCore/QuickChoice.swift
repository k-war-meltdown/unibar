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
