import AppKit
import ApplicationServices
import Observation
import UniBarCore

/// macOS's own switches, such as Dock auto-hide and Stage Manager. Each one is flipped the way a click in the real top bar
/// does it. UniBar then looks whether it has really changed, and tries the next way if not.
@MainActor @Observable final class MacSwitch {
    static let shared = MacSwitch()
    private(set) var stageManager = false
    private(set) var dockHides = false
    /// The way that worked last, for the test report.
    @ObservationIgnored private(set) var report = "never used"
    @ObservationIgnored private var busy: Set<String> = []

    private init() { refresh() }

    static let dock = "com.apple.dock.autohide", stage = "com.apple.windowmanager.stagemanager"

    func refresh() {
        let stage = Self.setting("com.apple.WindowManager", "GloballyEnabled"), dock = Self.setting("com.apple.dock", "autohide")
        if stage != stageManager { stageManager = stage }
        if dock != dockHides { dockHides = dock }
    }

    /// Does nothing when it is so already. The user can have changed it in macOS since UniBar looked last.
    func set(_ name: String, to wanted: Bool, in tray: TrayScanner) async {
        refresh()
        guard (name == Self.stage ? stageManager : dockHides) != wanted else { return }
        await flip(name, in: tray)
        await tray.refreshSwitches()
    }

    /// The switch in the real top bar is used when the user has it there.
    func flip(_ name: String, in tray: TrayScanner) async {
        await flip(name, icon: tray.icons.first { $0.id.localizedCaseInsensitiveContains(name.split(separator: ".").last ?? "") })
    }

    /// `icon` is the switch in the real top bar, if the user has it there.
    func flip(_ name: String, icon: TrayIcon?) async {
        guard busy.insert(name).inserted else { return }       // a double click counts once
        defer { busy.remove(name); refresh() }
        let before = await state(name, icon)
        for way in SwitchWay.all(for: name, hasState: before != nil) {
            guard await perform(way, icon, turnOn: before == false) else { continue }
            guard let before else { report = "\(name): \(way), has no state"; return }
            for _ in 0..<16 {
                try? await Task.sleep(for: .milliseconds(50))
                if let now = await state(name, icon), now != before { report = "\(name): \(way) worked"; return }
            }
        }
        report = "\(name): nothing worked"
    }

    /// The setting itself where UniBar knows it, otherwise what the switch says.
    private func state(_ name: String, _ icon: TrayIcon?) async -> Bool? {
        let small = name.lowercased()
        if small.contains("dock.autohide") { return Self.setting("com.apple.dock", "autohide") }
        if small.contains("stagemanager") { return Self.setting("com.apple.WindowManager", "GloballyEnabled") }
        guard let icon else { return nil }
        return await AXClient.shared.number(icon.node, kAXValueAttribute).map { $0 == 1 }
    }

    private func perform(_ way: SwitchWay, _ icon: TrayIcon?, turnOn: Bool) async -> Bool {
        switch way {
        case .click:
            guard let icon else { return false }
            // Icons slide when their neighbors change, so its place is read right before the click.
            let now = await AXClient.shared.frame(icon.node).flatMap { $0.width > 1 ? $0 : nil }
            return IconClick.click(now ?? icon.frame)
        case .press:
            guard let icon else { return false }
            return await AXClient.shared.press(icon.node)
        case .dockShortcut:                                     // Option-Command-D, macOS's own shortcut for it
            KeyPoster.shortcut(keyCode: 2, flags: [.maskAlternate, .maskCommand])
            return true
        case .stageManagerSetting:
            MacSettings().write(domain: "com.apple.WindowManager", key: "GloballyEnabled", value: .bool(turnOn))
            return true
        }
    }

    private static func setting(_ domain: String, _ key: String) -> Bool {
        CFPreferencesAppSynchronize(domain as CFString)
        return CFPreferencesGetAppBooleanValue(key as CFString, domain as CFString, nil)
    }
}
