import AppKit

/// Presses one of macOS's own icons in the real top bar.
@MainActor enum NativeItem {
    private static let owners = ["com.apple.MenuBarAgent", "com.apple.controlcenter", "com.apple.systemuiserver", "com.apple.Spotlight",
                                 "com.apple.TextInputMenuAgent"]

    static func all() async -> [MacIcon] {
        var icons: [MacIcon] = []
        for owner in owners {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: owner) {
                icons += await AXClient.shared.macIcons(app.processIdentifier)
            }
        }
        return icons
    }

    /// `name` is looked for in the identifier and the title, for example "clock" or "wifi".
    static func press(_ name: String) async -> Bool {
        for icon in await all() where icon.identifier.localizedCaseInsensitiveContains(name) || icon.title.localizedCaseInsensitiveContains(name) {
            if await AXClient.shared.press(icon.node) { return true }
        }
        return false
    }
}
