import AppKit
import SwiftUI
import UniBarCore

/// The menus of a right click. Each is about the thing that was clicked, and nothing happens before a line is chosen.
/// Apps, folders and the Trash have theirs in `AppMenu`.
@MainActor enum ItemMenu {
    private static func pop(_ groups: [[NSMenuItem]], above anchor: Anchor) { MenuPresenter.pop(NSMenu(groups: groups), above: anchor) }

    /// An empty part of the bar, and everything without a menu of its own.
    static func bar(_ app: AppState, above anchor: Anchor) {
        let settings = app.settings
        func choice<Value: Equatable>(_ title: String, _ path: WritableKeyPath<UniBarSettings, Value>, _ value: Value) -> NSMenuItem {
            ActionItem(title, isOn: settings.value[keyPath: path] == value) { withAnimation(.bar) { settings.value[keyPath: path] = value } }
        }
        let size = NSMenu(groups: [[choice("Small", \.size, .small), choice("Medium", \.size, .medium), choice("Large", \.size, .large)]])
        let names = NSMenu(groups: [[choice("App Name", \.titles, .app), choice("Window Title", \.titles, .window), choice("None", \.titles, TitleStyle.none)]])
        let current = QuickChoice.current(settings.value)
        let shows = NSMenu(groups: [QuickChoice.allCases.map { choice in
            ActionItem(choice.title, isOn: current == choice) { withAnimation(.bar) { choice.apply(to: &settings.value) } }
        }])
        var last: [NSMenuItem] = [ActionItem("UniBar Settings…") { SettingsWindow.shared.show(app: app) }]
        #if DEBUG
        last.append(ActionItem("Component Gallery") { ControlWindow.shared.show(app: app) })
        #endif
        last.append(ActionItem("Quit UniBar") { NSApp.terminate(nil) })
        let hiding = ActionItem("Hide Bar Automatically", isOn: settings.value.autoHide) { settings.value.autoHide.toggle() }
        pop([[hiding], [.item("Size", size), .item("Names", names), .item("Show", shows)],
             [ActionItem("Mission Control") { app.desktops.missionControl() }, ActionItem("Show Desktop") { app.desktops.showDesktop() }]
                + (app.canShowMenuBar ? [ActionItem("Show macOS Menu Bar") { app.showMenuBar() }] : []), last], above: anchor)
    }

    /// `showWindows` is nil for a desktop without windows.
    static func desktops(_ app: AppState, above anchor: Anchor, showWindows: (@MainActor () -> Void)?, showAll: @escaping @MainActor () -> Void) {
        pop([(showWindows.map { [ActionItem("Show Windows", perform: $0)] } ?? []) + [ActionItem("Show All Desktops") { showAll() }],
             [ActionItem("Mission Control") { app.desktops.missionControl() }, ActionItem("Show Desktop") { app.desktops.showDesktop() }]], above: anchor)
    }

    // MARK: UniBar's own controls

    static func wifi(_ app: AppState, above anchor: Anchor) {
        let isOn = app.wifi.state.isOn
        pop([[ActionItem(isOn ? "Turn Wi-Fi Off" : "Turn Wi-Fi On", isEnabled: app.wifi.state.exists) {
            app.wifi.setPower(!isOn) { UndoNote.tell($0, from: anchor) }
        }],
             [ActionItem("Wi-Fi Settings…") { SettingsPage.wifi.open() }]], above: anchor)
    }
    static func bluetooth(_ app: AppState, above anchor: Anchor) {
        let devices = app.bluetooth.devices.prefix(8).map { device in
            ActionItem(device.name, isOn: device.isConnected, isEnabled: !app.bluetooth.busy.contains(device.id)) { app.bluetooth.toggle(device) }
        }
        pop([devices, [ActionItem("Bluetooth Settings…") { SettingsPage.bluetooth.open() }]], above: anchor)
    }
    static func sound(_ app: AppState, above anchor: Anchor) {
        let outputs = app.sound.outputs.map { device in
            ActionItem(device.name, isOn: device.id == app.sound.output) { app.sound.choose(device, forInput: false) }
        }
        pop([[ActionItem("Mute", isOn: app.sound.isMuted, isEnabled: app.sound.canMute) { app.sound.setMuted(!app.sound.isMuted) }], outputs,
             [ActionItem("Sound Settings…") { SettingsPage.sound.open() }]], above: anchor)
    }
    static func language(_ app: AppState, above anchor: Anchor) {
        let sources = app.language.sources.map { source in
            ActionItem(source.name, isOn: source.id == app.language.current) { app.language.select(source) }
        }
        pop([sources, [ActionItem("Emoji & Symbols") { app.language.showEmoji(app.menus) }], [ActionItem("Keyboard Settings…") { SettingsPage.keyboard.open() }]],
            above: anchor)
    }
    static func battery(above anchor: Anchor) { pop([[ActionItem("Battery Settings…") { SettingsPage.battery.open() }]], above: anchor) }
    static func clock(_ app: AppState, above anchor: Anchor) {
        pop([[ActionItem("Notification Center") { NativeControls.notificationCenter(app) }],
             [ActionItem("Date & Time Settings…") { SettingsPage.dateTime.open() }]], above: anchor)
    }

    // MARK: Commands of the app in front

    static func keep(_ path: [String], _ menus: MenuController) -> NSMenuItem {
        let isKept = menus.isKept(path), isFull = !isKept && !menus.hasRoomToKeep()
        return ActionItem(isKept ? "Remove from Bar" : "Keep in Bar", detail: isFull ? "Three at most for each app" : nil, isEnabled: !isFull) { menus.toggleKept(path) }
    }
    static func kept(_ command: KeptCommand, _ app: AppState, above anchor: Anchor) { pop([[keep(command.path, app.menus)]], above: anchor) }

    // MARK: Menu bar icons

    /// UniBar's own menu of an icon. The right click itself belongs to the app of the icon, so this one needs the Option key.
    static func icon(_ icon: TrayIcon, _ app: AppState, above anchor: Anchor) {
        var first: [NSMenuItem] = []
        if icon.symbol != nil {
            first.append(ActionItem(icon.hasState ? icon.isOn ? "Turn Off" : "Turn On" : "Open") { app.tray.open(icon, from: anchor) })
        }
        pop([first, [ActionItem("Move Left") { app.tray.move(icon.id, by: -1) }, ActionItem("Move Right") { app.tray.move(icon.id, by: 1) }],
             [ActionItem("Hide in More Icons") { withAnimation(.bar) { app.settings.toggle(icon.id, in: \.trayHidden) } }, settings(app, .icons, "Icon Settings…")]],
            above: anchor)
    }

    /// Now Playing and the other live ones. Hiding also offers a way back, because it can hide more than the one that was clicked.
    static func live(_ icon: TrayIcon, _ app: AppState, above anchor: Anchor) {
        guard let owner = icon.pillOwner else { return }
        let name = owner == LivePill.media ? "Now Playing" : owner == LivePill.appControl ? "App Control" : "Timers and Others"
        pop([[ActionItem("Hide \(name)") {
            let was = app.settings.value
            withAnimation(.bar) { app.settings.value.hide(pillOf: owner) }
            UndoNote.show("\(name) \(name.hasSuffix("s") ? "are" : "is") hidden", from: anchor) {
                (app.settings.value.showNowPlaying, app.settings.value.showAppControl, app.settings.value.showOtherPills)
                    = (was.showNowPlaying, was.showAppControl, was.showOtherPills)
            }
        }], [settings(app, .icons, "Icon Settings…")]], above: anchor)
    }

    static func settings(_ app: AppState, _ page: SettingsTab, _ title: String) -> NSMenuItem {
        ActionItem(title) { SettingsWindow.shared.show(app: app, page: page) }
    }
}

extension QuickChoice {
    var title: String { self == .compact ? "Compact" : "Everything" }
}

/// Says what has just gone from the bar, and brings it back for five seconds.
@MainActor enum UndoNote {
    private static let id = "undo"
    static func show(_ text: String, from anchor: Anchor, undo: @escaping @MainActor () -> Void) { present(text, from: anchor, undo) }
    /// Something that cannot be taken back, or did not happen.
    static func tell(_ text: String, from anchor: Anchor) { present(text, from: anchor, nil) }

    private static func present(_ text: String, from anchor: Anchor, _ undo: (@MainActor () -> Void)?) {
        // The place stays where it is now, also when the item itself is gone.
        let spot = FixedAnchor(frame: anchor.frame, like: anchor)
        PopoverCenter.shared.show(id, from: spot) {
            HStack(spacing: 8) {
                Text(text).lineLimit(1).truncationMode(.middle)
                if let undo { Button("Undo") { PopoverCenter.shared.close(); withAnimation(.bar) { undo() } } }
            }
            .padding(.leading, Metrics.rowSide).frame(minHeight: Metrics.rowHeight)
        }
        Task {
            try? await Task.sleep(for: .seconds(5))
            if PopoverCenter.shared.openID == id { PopoverCenter.shared.close() }
        }
    }
}
