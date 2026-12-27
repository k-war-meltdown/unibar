/// What a click on an app does.
public enum AppClick: Equatable, Sendable {
    case launch, reopen, activate, showWindows, minimize
    public static func action(isRunning: Bool, isFront: Bool, openWindows: Int, minimizedWindows: Int) -> AppClick {
        if !isRunning { return .launch }
        if openWindows + minimizedWindows == 0 { return .reopen }
        if !isFront || openWindows == 0 { return .activate }
        return openWindows + minimizedWindows > 1 ? .showWindows : .minimize
    }
}
