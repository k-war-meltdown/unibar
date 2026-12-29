import AppKit
import Observation
import ServiceManagement
import SwiftUI
import UniBarCore

/// Owns every store. Views read from here and never talk to macOS themselves.
@MainActor @Observable final class AppState {
    static let shared = AppState()

    let settings: SettingsStore
    let bars = NativeBarController()
    let menus: MenuController
    let tray: TrayScanner

    let clock = ClockStore()
    let sound = SoundStore()
    let power = PowerStore()
    let load = LoadStore()
    let wifi = WiFiStore()
    let bluetooth = BluetoothStore()
    let media = MediaStore()
    let language = LanguageStore()
    let appearance = AppearanceStore()
    let focus: FocusStore

    let apps: AppStore
    let catalog: AppCatalog
    let windows: WindowStore
    let news: NewsStore
    let badges: BadgeReader
    let trash = TrashStore()

    let desktops: DesktopStore
    let work: WorkStore
    let arrivals: ArrivalStore
    let keeper: WindowKeeper
    let snapper: Snapper

    private(set) var permitted = Permission.isGiven
    private(set) var isRunning = false
    /// The arrow can move underneath a stationary pointer when the row folds.
    @ObservationIgnored var foldedAt: NSPoint?
    var showsAllApps = false {
        didSet {
            if oldValue && !showsAllApps { foldedAt = NSEvent.mouseLocation }
        }
    }
    @ObservationIgnored private var pauses: Set<String> = []
    @ObservationIgnored private var topBarTask: Task<Void, Never>?

    private init() {
        let settings = SettingsStore()
        self.settings = settings
        menus = MenuController(settings: settings)
        tray = TrayScanner(settings: settings)
        focus = FocusStore(settings: settings)
        apps = AppStore(settings: settings)
        catalog = AppCatalog(settings: settings)
        let windows = WindowStore(settings: settings)
        self.windows = windows
        news = NewsStore(windows: windows)
        badges = BadgeReader(news: news)
        desktops = DesktopStore(settings: settings)
        arrivals = ArrivalStore(settings: settings)
        let work = WorkStore(settings: settings, windows: windows, desktops: desktops)
        self.work = work
        desktops.willShow = { [weak windows, weak work] spaces in
            PillPanel.shared.stop("another desktop chosen")
            let ids = spaces.flatMap { work?.desktopWindows[$0] ?? [] }.map { CGWindowID($0.id) }
            windows?.show(confirmed: Set(ids))
        }
        desktops.switchFailed = { [weak windows] in windows?.desktopChanged() }
        keeper = WindowKeeper(settings: settings, windows: windows)
        snapper = Snapper(settings: settings, windows: windows)
        apps.didLaunch = { [weak self] in
            guard let self, showsAllApps, settings.value.autoExpandApps else { return }
            withAnimation(.bar) { self.showsAllApps = false }
        }
        media.audioChanged = { [weak tray] in tray?.lookSoon() }
        followPill()
    }

    /// macOS's pill comes and goes with what plays.
    private func followPill() {
        let hasPill = withObservationTracking { tray.mediaPill != nil } onChange: { [weak self] in Task { @MainActor in self?.followPill() } }
        if media.hasPill != hasPill { withAnimation(.bar) { media.hasPill = hasPill } }
    }

    /// Runs while the user can see the screen; stops while it is locked or asleep.
    func start() {
        guard !isRunning else { return }
        isRunning = true
        menus.start(); tray.start()
        clock.start(); sound.start(); power.start(); load.start(); wifi.start(); bluetooth.start()
        media.start(); language.start(); appearance.start(); focus.start()
        PillCamera.shared.show(tray.pills, isPlaying: media.isPlaying)          // stop() has forgotten their pictures
        NoticeMover.shared.start()
        apps.start(); catalog.start(); windows.start(); news.start(); badges.start(); trash.start()
        desktops.start(); keeper.start(); snapper.start()
        arrivals.start()
        work.start()                                // after the windows and desktops it reads
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        arrivals.stop()
        NoticeMover.shared.stop()
        work.stop()                                 // first, while its windows are still known
        TopBarHider.shared.show()
        TopBarReveal.shared.stop()
        PillPanel.shared.stop()
        LiveCopy.shared.stopAll()
        CoverCamera.shared.rest()
        PillCamera.shared.stop()
        DockLens.shared.stop()
        HoverLabel.shared.hide()
        menus.stop(); tray.stop()
        clock.stop(); sound.stop(); power.stop(); load.stop(); wifi.stop(); bluetooth.stop()
        media.stop(); language.stop(); appearance.stop(); focus.stop()
        apps.stop(); catalog.stop(); windows.stop(); news.stop(); badges.stop(); trash.stop()
        desktops.stop(); keeper.stop(); snapper.stop()
    }

    /// Everything rests while the screen is locked, asleep or used by someone else, whatever ends first.
    func pause(_ reason: String) { pauses.insert(reason); stop() }
    func resume(_ reason: String) {
        pauses.remove(reason)
        if pauses.isEmpty { start() }
    }

    func checkPermission() {
        let now = Permission.isGiven
        guard now != permitted else { return }
        permitted = now
        bars.send(.permission(now))
        if isRunning { stop(); start() }
    }

    #if DEBUG
    /// For drawings, which run without the permission.
    func pretendPermitted() { permitted = true }
    #endif

    /// macOS shows its menu bar all the time, so there is nothing to bring back.
    var canShowMenuBar: Bool { bars.machine.mode == .enhanced || UserDefaults.standard.bool(forKey: "_HIHideMenuBar") }

    /// Lets the pointer reach the top edge for 15 seconds, so the user can use macOS's own menu bar.
    func showMenuBar() {
        PopoverCenter.shared.close()
        topBarTask?.cancel()
        TopBarHider.shared.show()
        let isGuarded = bars.machine.mode == .enhanced
        if isGuarded { bars.wantTopBar(true, for: "button") }
        if let screen = NSScreen.main {
            PopoverCenter.shared.showCentered("menu-bar-hint", on: screen, keyboard: false) {
                Text("Move the pointer to the top edge").font(.title3).padding(8)
            }
        }
        topBarTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if Task.isCancelled { return }
            if PopoverCenter.shared.openID == "menu-bar-hint" { PopoverCenter.shared.close() }
            guard isGuarded else { return }
            try? await Task.sleep(for: .seconds(11))
            if !Task.isCancelled { bars.wantTopBar(false, for: "button") }
        }
    }
}
