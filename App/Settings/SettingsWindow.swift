import AppKit
import CoreBluetooth
import CoreLocation
import EventKit
import Observation
import ServiceManagement
import SwiftUI
import UniBarCore

/// A window that closes with Command-W, although UniBar has no menu of its own.
private final class PlainWindow: NSWindow {
    weak var navigation: SettingsNavigation?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" {
            performClose(nil)
            return true
        }
        if let navigation, ShortcutCenter.shared.recording == nil,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers {
            if key == "f" { navigation.findRequest += 1; return true }
            if let number = Int(key), (1...SettingsTab.allCases.count).contains(number) {
                navigation.open(SettingsTab.allCases[number - 1])
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// The page that is open. Kept outside the view, so a button elsewhere can choose one.
@MainActor @Observable final class SettingsNavigation {
    var tab: SettingsTab = .general
    var query = ""
    var findRequest = 0

    func open(_ page: SettingsTab) {
        query = ""
        tab = page
    }
}

/// Opens the settings window and the first-start window, one of each at most.
@MainActor final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private let navigation = SettingsNavigation()
    private var settings: NSWindow?
    private var welcome: NSWindow?
    private weak var app: AppState?

    /// Without a page, the one that was open last shows again.
    func show(app: AppState, page: SettingsTab? = nil) {
        self.app = app
        if let page { navigation.open(page) }
        let window = settings ?? make("UniBar Settings", NSSize(width: 720, height: 620), resizable: true,
                                      SettingsView(app: app, navigation: navigation))
        (window as? PlainWindow)?.navigation = navigation
        settings = window
        bringForward(window)
    }

    func showWelcome(app: AppState) {
        self.app = app
        let window = welcome ?? make("Welcome to UniBar", NSSize(width: 520, height: 460), resizable: false, WelcomeView(app: app) { [weak self] in
            self?.welcome?.close()
        })
        welcome = window
        bringForward(window)
    }

    private func make(_ title: String, _ size: NSSize, resizable: Bool, _ content: some View) -> NSWindow {
        let style: NSWindow.StyleMask = resizable ? [.titled, .closable, .miniaturizable, .resizable] : [.titled, .closable]
        let window = PlainWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.acceptsMouseMovedEvents = true         // a hidden bar can be called over this window, too
        window.title = title
        window.delegate = self
        window.contentView = NSHostingView(rootView: content.frame(minWidth: size.width, maxWidth: .infinity,
                                                                   minHeight: size.height - 60, maxHeight: .infinity))
        window.setContentSize(size)
        window.center()
        if resizable { window.setFrameAutosaveName("UniBar Settings") }
        return window
    }

    private func bringForward(_ window: NSWindow) {
        PopoverCenter.shared.close()
        NSApp.activate()
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    // Recording intercepts key presses throughout the app and suspends the global shortcuts.
    func windowDidResignKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === settings {
            ShortcutCenter.shared.stopRecording()
        }
    }

    /// The content goes away with the window, so nothing keeps checking permissions in the background.
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === welcome {
            app?.settings.value.welcomeDone = true
            welcome = nil
        }
        if window === settings {
            ShortcutCenter.shared.stopRecording()
            navigation.query = ""
            settings = nil
        }
        window.contentView = NSView()
    }
}

/// What macOS says about UniBar's permissions and login items. Looks again every two seconds while a window shows it.
@MainActor @Observable final class SystemState {
    private(set) var rescueReady = RescueAgent.isReady
    private(set) var opensAtLogin = false
    private(set) var screenRecording = false
    private(set) var location = false
    private(set) var bluetooth = false
    private(set) var calendars = false
    private(set) var topBarHides = true
    private(set) var conflicts: [String] = []
    @ObservationIgnored private let locationManager = CLLocationManager()

    private static let otherBars = ["boringbar", "ubar", "stablebar", "sketchybar", "bartender", "ice"]

    /// Runs until the view that started it goes away.
    func follow(_ app: AppState) async {
        while !Task.isCancelled {
            await refresh()
            app.checkPermission()
            try? await Task.sleep(for: .seconds(2))
        }
    }

    func refresh() async {
        let services = await Task.detached { (rescue: RescueAgent.isReady, login: SMAppService.mainApp.status == .enabled) }.value
        ShortcutCenter.shared.refreshEmergency()
        set(\.rescueReady, services.rescue)
        set(\.opensAtLogin, services.login)
        set(\.screenRecording, CGPreflightScreenCaptureAccess())
        set(\.location, locationManager.authorizationStatus == .authorizedAlways)
        set(\.bluetooth, CBManager.authorization == .allowedAlways)
        set(\.calendars, EKEventStore.authorizationStatus(for: .event) == .fullAccess)
        set(\.topBarHides, UserDefaults.standard.bool(forKey: "_HIHideMenuBar"))
        let names = NSWorkspace.shared.runningApplications.compactMap(\.localizedName)
        set(\.conflicts, names.filter { name in
            Self.otherBars.contains(name.lowercased()) || name.lowercased().hasPrefix("bartender ")
        })
    }

    private func set<Value: Equatable>(_ path: ReferenceWritableKeyPath<SystemState, Value>, _ value: Value) {
        if self[keyPath: path] != value { self[keyPath: path] = value }
    }
}

/// Opens UniBar when the user logs in, or stops doing so.
@MainActor enum LoginItem {
    static func set(_ on: Bool) -> String? {
        do {
            if on {
                if SMAppService.mainApp.status != .requiresApproval { try SMAppService.mainApp.register() }
            } else {
                try SMAppService.mainApp.unregister()
            }
            if on, SMAppService.mainApp.status == .requiresApproval {
                SMAppService.openSystemSettingsLoginItems()
                return "Allow UniBar under Login Items in System Settings."
            }
            return nil
        } catch { return "macOS did not accept this: \(error.localizedDescription)" }
    }
}

/// Changes how the Dock and the menu bar are kept away. Asks before the first change to the Dock.
@MainActor enum OldBars {
    private static let agreedKey = "agreedToDockChange"
    /// The way back matters most at this moment, so it names the keys that really work.
    private static func question() -> String {
        let info = "UniBar saves your Dock settings, changes them, and restarts the Dock. They come back when UniBar quits."
        guard let keys = ShortcutCenter.shared.emergencyInUse else { return info + " No emergency shortcut is confirmed." }
        return info + " You can also press \(KeyComboText.text(keys)) to quit and restore the Dock."
    }

    static func choose(_ mode: BarMode, app: AppState, done: @escaping @MainActor () -> Void = {}) {
        guard mode != .native else { set(.native, app, done); return }
        guard RescueAgent.isReady, mode != app.settings.value.mode || mode != app.bars.machine.mode else { return }
        if UserDefaults.standard.bool(forKey: agreedKey) { set(mode, app, done); return }
        MenuPresenter.confirm("Change the Dock's settings?", question(), button: "Continue") {
            UserDefaults.standard.set(true, forKey: agreedKey)
            set(mode, app, done)
        }
    }

    private static func set(_ mode: BarMode, _ app: AppState, _ done: @escaping @MainActor () -> Void) {
        guard !app.bars.removing else { return }
        app.settings.value.mode = mode
        app.bars.send(.choose(mode))
        Task {
            await app.bars.drain()
            done()
        }
    }
}

/// Puts the Mac back as it was and takes UniBar's own files away.
@MainActor enum Remover {
    static func ask(_ app: AppState) {
        MenuPresenter.confirm("Remove UniBar?", "The Dock comes back, and UniBar's settings are deleted. You cannot undo this. "
                              + "Then drag UniBar to the Trash.", button: "Remove", isDestructive: true) { Task { await remove(app) } }
    }

    private static func remove(_ app: AppState) async {
        guard app.bars.beginRemoval() else { return }
        app.settings.value.mode = .native
        await app.bars.drain()
        let journal = JournalFile.standard
        guard !FileManager.default.fileExists(atPath: journal.url.path) else {
            removalFailed(app, app.bars.message ?? "The original Dock settings are still saved.")
            return
        }
        let wasRunning = app.isRunning
        app.stop()
        app.settings.suspendSaving()
        await app.work.flushHistory()
        do {
            try await Task.detached {
                try journal.withLock {
                    // Another process may have written a new journal while the app drained.
                    guard try journal.load() == nil else { throw POSIXError(.EBUSY) }
                    try FileManager.default.removeItem(at: journal.url.deletingLastPathComponent())
                }
            }.value
        } catch {
            app.settings.resumeSaving()
            if wasRunning { app.start() }
            removalFailed(app, error.localizedDescription)
            return
        }
        try? await RescueAgent.remove()
        _ = LoginItem.set(false)
        UserDefaults.standard.removePersistentDomain(forName: AppIdentity.app)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        try? await Task.sleep(for: .milliseconds(500))
        exit(0)       // an ordinary quit would save the settings again
    }

    private static func removalFailed(_ app: AppState, _ reason: String) {
        app.bars.cancelRemoval()
        MenuPresenter.tell("UniBar could not be removed", reason, button: "Try Again") {
            Task { await remove(app) }
        }
    }
}
