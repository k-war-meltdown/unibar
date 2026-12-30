import AppKit
import ServiceManagement
import UniBarCore

/// Starts UniBar, passes macOS's events on, and makes sure the old bars come back at the end.
@main @MainActor final class UniBarApp: NSObject, NSApplicationDelegate {
    private static let delegate = UniBarApp()
    private lazy var app = AppState.shared
    private lazy var panels = PanelController(app: app)
    private lazy var switcher = WindowSwitcher(app: app)
    private var observers: [NSObjectProtocol] = []
    private var dockWatch: NSKeyValueObservation?
    private var dockPID: pid_t?
    private var isShuttingDown = false
    private var permissionLoop: Task<Void, Never>?

    static func main() {
        NSApplication.shared.delegate = delegate
        NSApplication.shared.setActivationPolicy(.accessory)      // no Dock icon and no menu of its own
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        app.start()
        panels.start()
        observe()
        defineShortcuts()
        Task {
            do { try await RescueAgent.install() } catch { NSLog("UniBar: rescue helper: %@", error.localizedDescription) }
            let mode = app.settings.value.mode
            if mode != .native && RescueAgent.isReady { app.bars.send(.choose(mode)) } else { app.bars.restoreLeftovers() }
        }
        if !app.settings.value.welcomeDone { SettingsWindow.shared.showWelcome(app: app) }
        watchPermission()
        #if DEBUG
        Snapshot.runIfAsked()
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        SettingsWindow.shared.show(app: app)
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        app.stop()
        Task {
            await app.bars.finish(shuttingDown: isShuttingDown)
            await app.work.flushHistory()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        app.settings.saveNow()
        app.stop()
    }

    private func defineShortcuts() {
        ShortcutCenter.shared.define(ShortcutCenter.standardDefinitions(
            app: app, launcher: { [weak self] in self?.panels.press("launcher") },
            switcher: { [weak self] in self?.switcher.trigger() }, keyboard: { [weak self] in self?.panels.focusKeyboard() }))
        ShortcutCenter.shared.apply(settings: app.settings)
    }

    /// macOS has no reliable notice for this, so UniBar looks every two seconds until it has the permission.
    private func watchPermission() {
        permissionLoop = Task { [weak self] in
            while !Task.isCancelled {
                self?.app.checkPermission()
                try? await Task.sleep(for: .seconds(Permission.isGiven ? 30 : 2))
            }
        }
    }

    private func observe() {
        let workspace = NSWorkspace.shared.notificationCenter, distributed = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (UniBarApp) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            })
        }
        on(workspace, NSWorkspace.willSleepNotification) { $0.app.pause("sleep") }
        on(workspace, NSWorkspace.didWakeNotification) { $0.app.resume("sleep"); $0.app.resume("display"); $0.app.bars.send(.settingsMayHaveChanged) }
        on(workspace, NSWorkspace.screensDidSleepNotification) { $0.app.pause("display") }
        on(workspace, NSWorkspace.screensDidWakeNotification) { $0.app.resume("display") }
        on(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.app.pause("session"); $0.app.bars.send(.session(active: false)) }
        on(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.app.resume("session"); $0.app.bars.send(.session(active: true)) }
        on(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.app.pause("lock"); $0.app.bars.send(.session(active: false)) }
        on(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.app.resume("lock"); $0.app.resume("display"); $0.app.bars.send(.session(active: true)) }
        on(distributed, Notification.Name("com.apple.accessibility.api")) { me in
            Task { try? await Task.sleep(for: .milliseconds(500)); me.app.checkPermission() }
        }
        on(.default, NSApplication.didChangeScreenParametersNotification) { $0.app.bars.send(.settingsMayHaveChanged) }
        on(workspace, NSWorkspace.willPowerOffNotification) { me in
            me.isShuttingDown = true
            Task { try? await Task.sleep(for: .seconds(60)); me.isShuttingDown = false }      // another app may have stopped the shutdown
            me.app.bars.send(.powerOff(opensAtLogin: SMAppService.mainApp.status == .enabled))
        }
        dockWatch = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self, let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return }
                defer { self.dockPID = pid }
                if let old = self.dockPID, old != pid { self.app.bars.send(.settingsMayHaveChanged) }
            }
        }
    }
}
