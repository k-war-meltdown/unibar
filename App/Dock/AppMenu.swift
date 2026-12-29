import AppKit
import ApplicationServices
import UniBarCore

/// The menus that open with a right click on an app, a folder or the Trash.
@MainActor enum AppMenu {
    /// `window` is set for the button of a single window. Its commands come first, and Quit is never more than one step away.
    static func make(for entry: AppEntry, window: WindowInfo?, app: AppState, showAll: @escaping @MainActor () -> Void) -> NSMenu {
        let running = entry.pid.flatMap { NSRunningApplication(processIdentifier: $0) }
        guard let pid = entry.pid, let running else { return NSMenu(groups: [entry.isAway ? [] : [ActionItem("Open") { app.apps.open(entry) }], options(entry, app)]) }
        let list = windowList(of: pid, app, showAll)
        var first = window.map { commands(for: $0, app) + (app.windows.windows(of: pid).count > 1 ? [.item("Windows", NSMenu(groups: [list]))] : []) } ?? list
        let targets = window.map { [$0] } ?? app.windows.windows(of: pid)
        for target in targets where app.windows.browserTabs.picker(in: target) != nil {
            let title = targets.count == 1 ? "All Tabs" : "All Tabs — \(target.shownTitle)"
            first.append(ActionItem(title) { app.windows.showTabPicker(in: target) })
        }
        if app.windows.windows(of: pid).contains(where: { !app.windows.browserTabs.tabs(in: $0).isEmpty }) {
            first.append(ActionItem("Show Windows and Tabs") { showAll() })
        }
        return NSMenu(groups: [first, window.map { watch($0, app) } ?? [], ownMenus(of: pid, name: entry.name), options(entry, app), ending(running, entry, app)])
    }

    /// For the Trash button.
    static func trash(app: AppState) -> NSMenu {
        NSMenu(groups: [[ActionItem("Open") { app.trash.open() },
                         ActionItem("Empty Trash…", isEnabled: app.trash.isFull != false) { app.trash.emptyAfterAsking() }],
                        app.trash.disks.map { disk in ActionItem("Eject “\(AppStore.name(of: disk))”") { app.trash.eject(disk) } }])
    }

    /// For the button of a folder on the bar.
    static func folder(_ url: URL, app: AppState) -> NSMenu {
        NSMenu(groups: [[ActionItem("Open in Finder") { NSWorkspace.shared.open(url) }], [ActionItem("Remove from UniBar") { app.apps.removeFolder(url.path) }]])
    }

    // MARK: Parts

    private static func commands(for window: WindowInfo, _ app: AppState) -> [NSMenuItem] {
        var items: [NSMenuItem] = [window.isMinimized ? ActionItem("Restore") { app.windows.focus(window) }
            : ActionItem("Minimize", isEnabled: !window.isFullScreen) { app.windows.minimize(window) }]
        // Where snapping does not work, the line is left out. Settings say why.
        if app.snapper.isOn, app.snapper.problem == nil, !window.isMinimized, !window.isFullScreen {
            let groups: [[SnapZone]] = [[.fill, .center], [.left, .right], [.leftThird, .middleThird, .rightThird],
                                        [.topLeft, .topRight, .bottomLeft, .bottomRight]]
            items.append(.item("Move & Resize", NSMenu(groups: groups.map { $0.map { zone in ActionItem(zone.title) { app.snapper.snap(window, to: zone) } } })))
        }
        return items + [ActionItem("Close Window") { app.windows.close(window) }]
    }

    /// Only a window that has shown a sign before can tell something.
    private static func watch(_ window: WindowInfo, _ app: AppState) -> [NSMenuItem] {
        guard app.news.canTell(window.id) else { return [] }
        return [ActionItem("Tell Me When It Changes", isOn: app.news.watched.contains(window.id)) { app.news.toggleWatch(window.id) }]
    }

    /// At most ten, so that the rest of the menu stays near the pointer.
    private static func windowList(of pid: pid_t, _ app: AppState, _ showAll: @escaping @MainActor () -> Void) -> [NSMenuItem] {
        let windows = app.windows.windows(of: pid), front = frontWindow(among: Set(windows.map(\.id)))
        var items: [NSMenuItem] = windows.prefix(10).map { window in
            let title = window.title.isEmpty ? "Untitled Window" : window.title
            let short = title.count > 60 ? title.prefix(38) + "…" + title.suffix(20) : title[...]
            let item = ActionItem(String(short), detail: window.isMinimized ? "Minimized" : nil, isOn: window.id == front) { app.windows.focus(window) }
            if title.count > 60 { item.toolTip = title }
            return item
        }
        if windows.count > 10 { items.append(ActionItem("Show All Windows") { showAll() }) }
        return items
    }

    /// The window list of macOS goes from front to back.
    private static func frontWindow(among ids: Set<CGWindowID>) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.lazy.compactMap { $0[kCGWindowNumber as String] as? CGWindowID }.first { ids.contains($0) }
    }

    /// macOS does not share the items an app adds to its Dock menu. Most of them are in the app's File menu too.
    private static func ownMenus(of pid: pid_t, name: String) -> [NSMenuItem] {
        [("Open Recent", OwnMenu.Part.recent), ("File Menu", .file)].map { .item($0, OwnMenu(title: $0, pid: pid, name: name, part: $1)) }
    }

    private static func options(_ entry: AppEntry, _ app: AppState) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if entry.id != AppStore.finder, entry.url.pathExtension == "app" {
            let isPinned = app.apps.pinned.contains(entry.id)
            items.append(ActionItem("Keep in UniBar", isOn: isPinned) { if isPinned { app.apps.unpin(entry.id) } else { app.apps.pin(entry.id) } })
            if !entry.isAway { items.append(loginItem(entry)) }
        }
        if entry.isAway { return items }
        return items + [ActionItem("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }]
    }

    private static func ending(_ running: NSRunningApplication, _ entry: AppEntry, _ app: AppState) -> [NSMenuItem] {
        let hide = running.isHidden ? ActionItem("Show \(entry.name)") { app.apps.activate(entry) } : ActionItem("Hide \(entry.name)") { running.hide() }
        guard entry.id != AppStore.finder else { return [hide] }
        let quit = ActionItem("Quit \(entry.name)") { running.terminate() }
        quit.keyEquivalentModifierMask = []
        // An alternate item takes the place of the one above it while Option is held.
        let force = ActionItem("Force Quit \(entry.name)…") {
            MenuPresenter.confirm("Force \(entry.name) to quit?", "You will lose any changes that are not saved.", button: "Force Quit", isDestructive: true) {
                running.forceTerminate()
            }
        }
        force.keyEquivalentModifierMask = .option
        force.isAlternate = true
        return [hide, quit, force]
    }

    // MARK: Open at Login

    /// Remembers what the tick shows.
    @MainActor private final class Tick { var isOn = false }
    private static let allowedKey = "loginItemsAllowed"

    private static func loginItem(_ entry: AppEntry) -> NSMenuItem {
        let tick = Tick(), path = entry.url.path
        let item = ActionItem("Open at Login") {
            let wanted = !tick.isOn
            Task { await setLogin(path, wanted) }
        }
        let wasAllowed = UserDefaults.standard.bool(forKey: allowedKey)
        if !wasAllowed { item.toolTip = "macOS asks once before UniBar can see and change your login items." }
        Task {
            if wasAllowed { _ = await AppleEventCall.startSystemEvents() }
            guard let isOn = await Task.detached(operation: { AppleEventCall.opensAtLogin(path) }).value else { return }
            tick.isOn = isOn
            item.state = isOn ? .on : .off
            item.toolTip = nil
        }
        return item
    }

    private static func setLogin(_ path: String, _ wanted: Bool) async {
        guard await AppleEventCall.startSystemEvents() else { failed(); return }
        let trouble = await Task.detached { AppleEventCall.setOpensAtLogin(path, wanted) }.value
        UserDefaults.standard.set(trouble != .denied, forKey: allowedKey)
        switch trouble {
        case nil: break
        case .denied: AppleEventCall.explainDenied("System Events", "choose Open at Login")
        case .failed: failed()
        }
    }

    private static func failed() {
        MenuPresenter.tell("The login item was not changed", "You can change it in System Settings, under General, Login Items.",
                           button: "Open Settings…") { RescueAgent.openSettings() }
    }
}

/// The File menu of a running app, or its Open Recent part. It is read when it opens.
@MainActor private final class OwnMenu: NSMenu, NSMenuDelegate {
    enum Part { case file, recent }
    private let pid: pid_t
    private let name: String
    private let part: Part
    private var isLoading = false

    init(title: String, pid: pid_t, name: String, part: Part) {
        self.pid = pid
        self.name = name
        self.part = part
        super.init(title: title)
        autoenablesItems = false
        delegate = self
        note("Loading…")
    }
    required init(coder: NSCoder) { fatalError("not used") }

    func menuWillOpen(_ menu: NSMenu) { Task { await load() } }

    private func note(_ text: String) {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        addItem(item)
    }

    private func load() async {
        guard !isLoading else { return }
        isLoading = true
        let found = await find()
        removeAllItems()
        guard let found, !found.lines.isEmpty else {
            note(!Permission.isGiven ? "Permission Needed" : part == .recent ? "No Recent Items" : "No File Menu")
            return
        }
        let run: RunLine = { [pid, name] line, path in Task { await AppCommands.run(line, path, pid: pid, name: name) } }
        for line in found.lines { addItem(line.isSeparator ? .separator() : MirroredItem(line, path: found.path + [line.title], run: run)) }
    }

    /// The File menu comes third, after the Apple menu and the app's own menu, also when it has a translated name.
    private func find() async -> (lines: [AXMenuLine], path: [String])? {
        let client = AXClient.shared
        guard let bar = await client.child(client.app(pid), kAXMenuBarAttribute) else { return nil }
        let titles = await client.lines(ofMenu: bar).filter { !$0.title.isEmpty }
        guard let file = titles.first(where: { $0.title == "File" }) ?? (titles.count > 3 ? titles[2] : nil), let menu = file.submenu
        else { return nil }
        let lines = await client.lines(ofMenu: menu)
        if part == .file { return (lines, [file.title]) }
        guard let recent = lines.first(where: { $0.title.hasPrefix("Open Recent") || $0.title.hasPrefix("Recent") }), let list = recent.submenu
        else { return nil }
        return (await client.lines(ofMenu: list), [file.title, recent.title])
    }
}

/// Runs a menu command of any open app.
@MainActor enum AppCommands {
    /// Brings the app forward first, because many commands act on its front window.
    static func run(_ line: AXMenuLine, _ path: [String], pid: pid_t, name: String) async {
        let client = AXClient.shared
        _ = await client.bringForward(pid)
        if await client.press(line.node) { return }
        if let again = await find(path, pid: pid), await client.press(again) { return }
        MenuPresenter.tell("\(name) did not accept “\(line.title)”", "You can choose it in the app's own menu instead.",
                           button: "Show \(name)") {
            Task { _ = await AXClient.shared.bringForward(pid) }
        }
    }

    /// Finds a command again by its titles, for menus the app has rebuilt in the meantime.
    private static func find(_ path: [String], pid: pid_t) async -> AXNode? {
        let client = AXClient.shared
        guard var menu = await client.child(client.app(pid), kAXMenuBarAttribute) else { return nil }
        for title in path.dropLast() {
            guard let next = await client.lines(ofMenu: menu).first(where: { $0.title == title })?.submenu else { return nil }
            menu = next
        }
        return await client.lines(ofMenu: menu).first { $0.title == path.last }?.node
    }
}

extension SnapZone {
    /// The same words in the menu, in the layouts and in the settings.
    var title: String {
        switch self {
        case .left: "Left Half"
        case .right: "Right Half"
        case .fill: "Fill"
        case .center: "Center"
        case .topLeft: "Top Left"
        case .topRight: "Top Right"
        case .bottomLeft: "Bottom Left"
        case .bottomRight: "Bottom Right"
        case .leftThird: "Left Third"
        case .middleThird: "Middle Third"
        case .rightThird: "Right Third"
        }
    }
}
