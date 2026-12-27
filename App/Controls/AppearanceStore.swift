import Foundation
import Observation

/// Light or dark, for the whole Mac. UniBar's own look can differ, so this reads the Mac's setting.
@MainActor @Observable final class AppearanceStore {
    private(set) var isDark = false
    private(set) var isChanging = false
    private(set) var problem: String?
    /// macOS did not allow it, so a page of System Settings can help.
    private(set) var isDenied = false
    @ObservationIgnored private var watch: DistributedWatch?

    func start() {
        stop()
        watch = DistributedWatch("AppleInterfaceThemeChangedNotification") { [weak self] _ in self?.read() }
        read()
    }

    func stop() {
        watch?.stop()
        watch = nil
    }

    func read() {
        if problem != nil { problem = nil }
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        if dark != isDark { isDark = dark }
    }

    /// Asks System Events to switch. macOS asks the user once whether UniBar may do that.
    func setDark(_ dark: Bool) {
        guard !isChanging else { return }
        isChanging = true
        problem = nil
        Task {
            let result = await ControlWork.script("tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark)")
            isChanging = false
            if result.isOK { isDark = dark } else {
                isDenied = result.error.contains("-1743")
                problem = isDenied ? "macOS did not allow it. Turn on System Events for UniBar." : "Dark Mode did not change. Try again."
            }
        }
    }
}
