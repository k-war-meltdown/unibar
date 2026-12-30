import AppKit
import Observation
import UniBarCore
import UniformTypeIdentifiers

/// One line of the launcher, whatever it stands for.
enum LauncherItem: Identifiable {
    case file(ContinueRow), window(OtherWindow), app(CatalogApp), command(FoundCommand)
    /// The window the user was in before a break, and what has happened since.
    case back(OtherWindow), news(NewsRow)
    case closed(ClosedWindow)
    /// A line that arranges windows, a switch of the Mac, and a command of an app that is not in front.
    case plan([LineStep]), toggle(ToggleMatch), appCommand(FoundCommand, LineApp)
    var id: String {
        switch self {
        case .back(let window): "back-\(window.id)"
        case .news(let row): "news-" + row.id
        case .closed(let window): "closed-" + window.id
        case .plan: "plan"
        case .toggle(let match): "toggle-" + match.toggle.rawValue
        case .appCommand(let command, let app): "command-\(app.id)-\(command.id)"
        case .file(let row): "file-" + row.path
        case .window(let window): "window-\(window.id)"
        case .app(let app): "app-" + app.id
        case .command(let command): "command-\(command.id)"
        }
    }
}

struct LauncherGroup: Identifiable {
    let title: String
    let items: [LauncherItem]
    var id: String { title }
}

/// What the launcher shows and does. The view only draws it.
@MainActor @Observable final class ContinueModel {
    let app: AppState
    var query = "" { didSet { if query != oldValue { queryChanged() } } }
    var scope = LauncherScope.all {
        didSet {
            guard oldValue != scope, !text.isEmpty else { return }
            groups = []; selected = nil; shownText = ""
            queryChanged()
        }
    }
    /// The user wants today's list of apps instead of the recent work.
    var showsApps = false { didSet { if showsApps != oldValue { update(keeps: false) } } }
    private(set) var groups: [LauncherGroup] = [] { didSet { items = groups.flatMap(\.items) } }
    private(set) var state = ContinueState.learning
    private(set) var selected: String?
    private(set) var isSearching = false
    /// What was just taken from the list, and the way back.
    private(set) var hidden: (text: String, undo: @MainActor () -> Void)?
    /// The file whose path was just copied. Its row says so for a moment.
    private(set) var copied: String?

    @ObservationIgnored private weak var anchor: Anchor?
    @ObservationIgnored private let index = CommandIndex()
    @ObservationIgnored private var isIndexed = false
    /// The commands of an app that the text names, when it is not the one in front.
    @ObservationIgnored private let otherIndex = CommandIndex()
    @ObservationIgnored private var otherApp: String?
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var openingFile: Task<Void, Never>?
    /// Return was pressed before the search was done. The first result opens as soon as it is there.
    @ObservationIgnored private var opensFirst = false
    /// The user moved to a row of these results. Until then the best match stays selected.
    @ObservationIgnored private var hasChosen = false
    /// The text that the shown results belong to.
    @ObservationIgnored private var shownText = ""
    let hover = LauncherHover()
    @ObservationIgnored private var announcing: Task<Void, Never>?
    @ObservationIgnored private var announced = ""
    /// Only a break that the user has seen here is over.
    @ObservationIgnored private var hasShownBreak = false

    /// As many rows as can be seen without scrolling.
    private static let room = 10

    init(app: AppState, anchor: Anchor) {
        self.app = app
        self.anchor = anchor
        // The break is noticed every few seconds, and the user can be faster. macOS's own switches can have changed, too.
        app.news.tick()
        MacSwitch.shared.refresh()
        update(keeps: false)
    }

    private(set) var items: [LauncherItem] = []
    var text: String { query.trimmingCharacters(in: .whitespaces) }
    /// The page with recent work, and not a search or the list of apps.
    var isPage: Bool { text.isEmpty && !showsApps && state == .ready }
    private(set) var pinnedApps: [CatalogApp] = []
    var resultsAreCurrent: Bool { shownText == text }
    var selectedFile: ContinueRow? { resultsAreCurrent ? items.first { $0.id == selected }.flatMap(file) : nil }
    /// A window that shows a file can do everything a file can.
    func file(_ item: LauncherItem) -> ContinueRow? {
        switch item {
        case .file(let row): row
        case .window(let window), .back(let window):
            window.file.map { ContinueRow(path: $0, app: window.appID, reason: .none, isPinned: app.settings.value.continuePinned.contains($0)) }
        default: nil
        }
    }

    func appear() async {
        async let new: Void = app.arrivals.opened()
        async let signs: Void = app.badges.lookNow()
        await app.work.refresh()
        if text.isEmpty { update(keeps: true) }
        await app.work.confirmFront()
        await new
        await signs
        if text.isEmpty { update(keeps: true) }
    }

    func disappear() {
        app.arrivals.closedAgain()
        search?.cancel()
        openingFile?.cancel()
        announcing?.cancel()
        index.stop()
        otherIndex.stop()
        if PopoverCenter.shared.openID != "launcher" { app.work.notice = nil }
        if hasShownBreak { app.news.looked() }
    }

    /// `keeps` leaves the selection on its row, for a list that changed by itself.
    func update(keeps: Bool) {
        guard text.isEmpty else { startSearch(); return }
        search?.cancel()
        (search, isSearching, opensFirst, shownText) = (nil, false, false, "")
        let since = sinceYouLeft()
        var context = app.work.context(front: app.apps.frontID)
        // After a break the window in front is where the user wants to go on, so it is listed too.
        if app.news.away.isFresh(at: .now) { context.frontWindow = since.place }
        let page = WorkPage.make(app.work.history, context, new: app.arrivals.files, windows: app.work.all, recent: app.work.recent,
                                 room: Self.room - since.items.count)
        state = .of(isOn: app.settings.value.showContinue, isPermitted: app.permitted, files: page.pinned.count + page.closed.count + page.new.count,
                    windows: page.open.count + since.items.count)
        let pins = app.settings.value.launcherPinned, recent = state == .ready && !showsApps
        let all = recent && pins.isEmpty ? [] : app.catalog.all(with: app.apps.entries)
        let pinned = pins.compactMap { id in all.first { $0.id == id } }
        if pinnedApps != pinned { pinnedApps = pinned }
        if recent {
            hasShownBreak = hasShownBreak || app.news.away.isFresh(at: .now)
            show([LauncherGroup(title: "Since You Left", items: since.items),
                  LauncherGroup(title: "Continue", items: page.open.map(LauncherItem.window)),
                  LauncherGroup(title: "Pinned", items: page.pinned.map(LauncherItem.file)),
                  LauncherGroup(title: "Closed", items: page.closed.map { row in
                      switch row { case .file(let file): .file(file); case .window(let window): .closed(window) }
                  }),
                  LauncherGroup(title: "Just Arrived", items: page.new.map(LauncherItem.file))], keeps: keeps)
        } else {
            let ids = Set(pinned.map(\.id))
            show([LauncherGroup(title: "Pinned", items: pinned.map(LauncherItem.app)),
                  LauncherGroup(title: "All Apps", items: all.filter { !ids.contains($0.id) }.map(LauncherItem.app))], keeps: keeps)
        }
    }

    /// The window from before the break and up to two apps with news. Nothing when nothing has happened.
    private func sinceYouLeft() -> (items: [LauncherItem], place: Int?) {
        guard app.news.away.isFresh(at: .now), let left = app.news.away.last else { return ([], nil) }
        let news = app.news.desk.list(since: left.from).prefix(2).map { LauncherItem.news(NewsRow($0, app)) }
        guard !news.isEmpty else { return ([], nil) }
        let place = left.window.flatMap { id in OtherWindows.rows(app.work.all.filter { $0.id == id }, recent: [], shownFiles: [], limit: 1).first }
        return ((place.map { [.back($0)] } ?? []) + news, left.window)
    }

    private func show(_ new: [LauncherGroup], keeps: Bool) {
        let before = items.map(\.id)
        groups = new.filter { !$0.items.isEmpty }
        let now = items.map(\.id)
        selected = RowSelection.shown(selected, hasChosen: keeps, was: before, now: now)
        hover.hold()         // rows that move under a resting pointer do not count as pointing
    }

    private func queryChanged() {
        if text.isEmpty { scope = .all }
        openingFile?.cancel()
        (opensFirst, hasChosen) = (false, false)
        announcing?.cancel()
        app.work.notice = nil
        if !text.isEmpty, !isIndexed {
            isIndexed = true
            index.read(app.menus)
        }
        update(keeps: false)
    }

    /// The commands of the app in front arrive while the user types.
    var commandCount: Int { index.commands.count + otherIndex.commands.count + (index.isReading ? 0 : 1) + (otherIndex.isReading ? 0 : 1) }

    /// The apps that a line can name. The front app's commands are found without its name.
    private func lineApps(_ catalog: [CatalogApp]) -> [LineApp] {
        let open = Set(app.apps.running.map { AppStore.id($0) })
        return catalog.map { LineApp(id: $0.id, name: $0.name, isOpen: open.contains($0.id)) }
    }

    /// "safari new window": reads the menus of that app once, while the user goes on typing.
    private func readOther(_ command: AppCommand?) -> [FoundCommand] {
        guard let command, let pid = app.apps.running.first(where: { AppStore.id($0) == command.app.id })?.processIdentifier else { return [] }
        if command.app.id == app.apps.frontID { return index.commands }
        if otherApp != command.app.id { otherApp = command.app.id; otherIndex.read(pid: pid) }
        return otherIndex.commands
    }

    /// Only switches this Mac has.
    private func toggles(_ text: String) -> [ToggleMatch] {
        QuickLine.toggles(text).filter { match in
            switch match.toggle { case .mute: app.sound.canMute; case .wifi: app.wifi.state.exists; case .darkMode, .stageManager: true }
        }
    }

    private func startSearch() {
        search?.cancel()
        isSearching = true
        let text = text, commands = index.commands, history = app.work.history, context = app.work.context(front: app.apps.frontID), scope = scope
        let windows = app.work.all, arrivals = app.arrivals.files
        let catalog = scope.includes(.apps) || scope.includes(.commands) ? app.catalog.all(with: app.apps.entries) : []
        let known = scope.includes(.commands) ? lineApps(catalog) : []
        let planApps = app.snapper.isOn ? known : [], switches = toggles(text), named = QuickLine.command(text, apps: known)
        let others = scope.includes(.commands) ? readOther(named) : []
        let counts = app.settings.value.launchCounts
        search = Task { [weak self] in
            guard !Task.isCancelled else { return }
            async let ranked = AppCatalog.matches(text, in: catalog, counts: counts, limit: scope.limit(for: .apps))
            async let ofApp = CommandIndex.matches(others, named?.words ?? "", limit: scope.limit(for: .commands))
            let found = await Self.find((text, scope, planApps), commands, history, context, windows, arrivals), direct = await ofApp, apps = await ranked
            guard !Task.isCancelled, let self else { return }
            var all: [SearchGroup: (group: LauncherGroup, best: Int)] = [:]
            func add(_ id: SearchGroup, _ title: String, _ items: [LauncherItem], _ best: Int?) {
                if let best, !items.isEmpty { all[id] = (LauncherGroup(title: title, items: items), best) }
            }
            add(.steps, "Windows", found.steps.isEmpty ? [] : [.plan(found.steps)], 0)
            add(.switches, "Switches", switches.map(LauncherItem.toggle), switches.contains(where: \.isWhole) ? 0 : 2)
            if let named { add(.commands, "Commands", direct.map { .appCommand($0.0, named.app) }, direct.first?.1) }
            add(.apps, "Apps", apps.map(LauncherItem.app), apps.first.flatMap { SearchRank.score($0.name, for: text) })
            add(.windows, "Open Windows", found.windows.map { .window($0.0) }, found.windows.first?.1)
            add(.closed, "Closed Windows", found.closed.map { .closed($0.0) }, found.closed.first?.1)
            add(.files, "Files", found.files.map(LauncherItem.file), found.files.first.flatMap { SearchRank.score($0.name, for: text) })
            if all[.commands] == nil { add(.commands, "Commands", found.commands.map { .command($0.0) }, found.commands.first?.1) }
            show(SearchGroup.order(all.mapValues(\.best)).filter(scope.includes).compactMap { all[$0]?.group }, keeps: hasChosen)
            (isSearching, shownText) = (false, text)
            if opensFirst { opensFirst = false; open() } else { announce() }
        }
    }

    private struct Found: Sendable {
        var steps: [LineStep]
        var files: [ContinueRow]
        var windows: [(OtherWindow, Int)]
        var closed: [(ClosedWindow, Int)]
        var commands: [(FoundCommand, Int)]
    }

    @concurrent private nonisolated static func find(_ query: (String, LauncherScope, [LineApp]), _ commands: [FoundCommand], _ history: WorkHistory,
                                                     _ context: ContinueContext, _ windows: [OtherWindow], _ arrivals: [ArrivedFile]) async -> Found {
        let (text, scope, planApps) = query
        let rows = scope.includes(.windows) ? OtherWindows.rows(windows, recent: [], shownFiles: [], limit: windows.count, groupUntitled: scope == .all) : []
        let titled = rows.compactMap { window -> (OtherWindow, Int)? in
            [window.title, window.app].compactMap { SearchRank.score($0, for: text) }.min().map { (window, $0) }
        }
        let open = Set(windows.compactMap { window in window.appID.map { "\($0)/\(WindowName.clean(window.title, app: window.app))" } })
        let closed = history.windows.filter { scope.includes(.closed) && !open.contains($0.id) }.sorted { $0.last > $1.last }
            .compactMap { window in SearchRank.score(window.title, for: text).map { (window, $0) } }
        let limit = scope.limit(for: .files), known = limit > 0 ? ContinueRank.matches(text, in: history, context, limit: limit) : []
        return Found(steps: planApps.isEmpty || Task.isCancelled ? [] : QuickLine.steps(text, apps: planApps),
                     files: limit > 0 ? Arrivals.matches(text, arrivals, known, context, limit: limit) : [],
                     windows: Array(titled.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }
                        .map(\.element).prefix(scope.limit(for: .windows))),
                     closed: Array(closed.enumerated().sorted { ($0.element.1, $0.offset) < ($1.element.1, $1.offset) }.map(\.element).prefix(scope.limit(for: .closed))),
                     commands: CommandIndex.best(commands, for: text, limit: scope.limit(for: .commands)))
    }

    func point(at id: String) -> Bool {
        guard items.contains(where: { $0.id == id }) else { return false }
        hasChosen = resultsAreCurrent
        guard selected != id else { return false }
        selected = id
        return true
    }

    func move(_ step: Int) {
        selected = RowSelection.move(selected, by: step, in: items.map(\.id))
        hasChosen = shownText == text
        hover.hold()
        announcing?.cancel()
        guard NSWorkspace.shared.isVoiceOverEnabled, let item = items.first(where: { $0.id == selected }) else { return }
        AccessibilityNotification.Announcement(spoken(item)).post()
    }

    /// Says which result Return would open, once the user stops typing.
    private func announce() {
        announcing?.cancel()
        guard NSWorkspace.shared.isVoiceOverEnabled, !index.isReading || !items.isEmpty else { return }
        let news = items.first { $0.id == selected }.map(spoken) ?? "Nothing found"
        guard news != announced else { return }
        announcing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.announced = news
            AccessibilityNotification.Announcement(news).post()
        }
    }

    /// Name, reason and place in the list.
    func spoken(_ item: LauncherItem) -> String {
        let id = item.id
        let place = items.firstIndex { $0.id == id }.map { ", \($0 + 1) of \(items.count)" } ?? ""
        return switch item {
        case .file(let row): "\(row.name), \(row.isPinned ? "pinned, " : "")\(ContinueText.reason(row))\(place)"
        case .window(let window): "\(ContinueText.spoken(window))\(place)"
        case .back(let window): "\(window.title), you were here\(place)"
        case .news(let row): "\(row.title), \(row.detail)\(place)"
        case .closed(let window): "\(window.title), closed, opens \(window.name)\(place)"
        case .plan(let steps): "\(steps.map(ContinueText.step).joined(separator: ", "))\(place)"
        case .toggle(let match): "\(match.title), \(isOn(match.toggle) ? "on" : "off")\(place)"
        case .appCommand(let command, let owner): "\(command.line.title), command of \(owner.name)\(place)"
        case .app(let app): "\(app.name)\(place)"
        case .command(let command): "\(command.line.title), command\(place)"
        }
    }

    // MARK: Opening

    func open() {
        if shownText != text { opensFirst = true; return }
        if let item = items.first(where: { $0.id == selected }) { open(item) }
    }

    func open(_ item: LauncherItem) {
        guard shownText == text else { return }
        openingFile?.cancel()
        app.work.notice = nil
        switch item {
        case .file(let row): withFile(row) { work, _ in await work.open(row.path, app: row.app) }
        case .window(let window), .back(let window):
            PopoverCenter.shared.close()
            finish { await $0.go(to: window) }
        case .news(let row):
            PopoverCenter.shared.close()
            WindowTrip.visit(row.news, app)
        case .closed(let window):
            PopoverCenter.shared.close()
            finish { await $0.reopen(window) }
        case .plan(let steps):
            PopoverCenter.shared.close()
            if let anchor { Task { [app] in await Arranger.run(steps, app, from: anchor) } }
        case .toggle(let match): flip(match)
        case .appCommand(let command, let owner):
            UserChoice.made()
            PopoverCenter.shared.close()
            guard let pid = app.apps.running.first(where: { AppStore.id($0) == owner.id })?.processIdentifier else { return }
            Task { await AppCommands.run(command.line, command.path, pid: pid, name: owner.name) }
        case .app(let item): open(item)
        case .command(let command):
            UserChoice.made()
            PopoverCenter.shared.close()
            app.menus.run(command.line, command.path)
        }
    }

    // MARK: Switches

    func isOn(_ toggle: MacToggle) -> Bool {
        switch toggle {
        case .darkMode: app.appearance.isDark
        case .mute: app.sound.isMuted
        case .wifi: app.wifi.state.isOn
        case .stageManager: MacSwitch.shared.stageManager
        }
    }

    /// The launcher stays open, so the switch can be seen moving.
    func flip(_ match: ToggleMatch) {
        if match.toggle == .stageManager { MacSwitch.shared.refresh() }
        let now = isOn(match.toggle), wanted = match.wants ?? !now
        guard wanted != now else { return }
        switch match.toggle {
        case .darkMode: app.appearance.setDark(wanted)
        case .mute: app.sound.setMuted(wanted)
        case .wifi: app.wifi.setPower(wanted)
        case .stageManager: Task { [app] in await MacSwitch.shared.set(MacSwitch.stage, to: wanted, in: app.tray) }
        }
    }

    func open(_ item: CatalogApp) {
        PopoverCenter.shared.close()
        app.apps.open(entry(item))
    }

    func open(_ row: ContinueRow, with place: URL) { withFile(row) { work, url in await work.open(url, with: place) } }

    func entry(_ item: CatalogApp) -> AppEntry {
        let pid = app.apps.running.first { AppStore.id($0) == item.id }?.processIdentifier
        return AppEntry(id: item.id, name: item.name, url: item.url, pid: pid, isPinned: false, isRecent: false)
    }

    /// The launcher stays open until it is clear that the file is still there.
    private func withFile(_ row: ContinueRow, _ action: @escaping @MainActor (WorkStore, URL) async -> String?) {
        openingFile?.cancel()
        openingFile = Task {
            let exists = await app.work.isThere(row.path)
            guard !Task.isCancelled, PopoverCenter.shared.openID == "launcher" else { return }
            guard exists else {
                app.work.notice = "“\(row.name)” was moved or deleted, or its disk is not connected."
                update(keeps: true)
                return
            }
            PopoverCenter.shared.close()
            finish { await action($0, URL(filePath: row.path)) }
        }
    }

    /// Switching desktops closes every popover, so trouble opens the launcher again and says what happened.
    private func finish(_ action: @escaping @MainActor (WorkStore) async -> String?) {
        Task { [app, weak anchor] in
            guard let trouble = await action(app.work), let anchor else { return }
            LauncherView.open(app, from: anchor, notice: trouble)
        }
    }

    // MARK: New downloads and screenshots

    /// The launcher closes while macOS asks its own questions, and comes back with the answer.
    func allowArrivals() {
        app.settings.value.arrivalsAllowed = true
        PopoverCenter.shared.close()
        Task { [app, weak anchor] in
            await app.arrivals.read()
            if let anchor { LauncherView.open(app, from: anchor, notice: ContinueText.closed(app.arrivals.closed)) }
        }
    }

    func declineArrivals() { app.settings.value.showArrivals = false }

    // MARK: What can be done with a file

    func isFolder(_ path: String) -> Bool { app.work.isFolder(path) || app.arrivals.files.contains { $0.path == path && $0.isFolder } }

    func togglePin(_ row: ContinueRow) {
        app.settings.toggle(row.path, in: \.continuePinned)
        update(keeps: true)
    }

    func hide(_ row: ContinueRow) {
        let path = row.path, pin = app.settings.value.continuePinned.firstIndex(of: path)
        hidden = ("“\(row.name)” is hidden", { [weak self, settings = app.settings] in
            settings.value.continueHidden.removeAll { $0 == path }
            if let pin { settings.value.continuePinned.insert(path, at: min(pin, settings.value.continuePinned.count)) }
            self?.update(keeps: true)
            if let id = self?.items.first(where: { $0.id == "file-" + path })?.id { self?.selected = id }
        })
        app.settings.value.continuePinned.removeAll { $0 == row.path }
        app.settings.value.continueHidden.append(row.path)
        update(keeps: true)
    }

    func undoHide() {
        guard let hidden else { return }
        self.hidden = nil
        hidden.undo()
    }

    /// Takes one closed window from the list.
    func forget(_ window: ClosedWindow) {
        guard let undo = app.work.forget(window) else { update(keeps: true); return }
        hidden = ("“\(window.title)” is gone from the list", { [weak self] in undo(); self?.update(keeps: true) })
        update(keeps: true)
    }

    /// Nothing of this app is remembered any more. Its open windows still show, because they are there.
    func skip(_ id: String, _ name: String) {
        let undo = app.work.skip(id)
        hidden = ("\(name) is not remembered", { [weak self] in undo(); self?.update(keeps: true) })
        update(keeps: true)
    }

    func showInFinder(_ row: ContinueRow) {
        withFile(row) { _, url in NSWorkspace.shared.activateFileViewerSelecting([url]); return nil }
    }

    func copyPath(_ row: ContinueRow) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(row.path, forType: .string)
        AccessibilityNotification.Announcement("Path copied").post()
        copied = row.path
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if copied == row.path { copied = nil }
        }
    }

    /// The same choices as in the row's own menu, for the keyboard.
    func chooseApp(for row: ContinueRow) {
        let choices = FileKind.apps(for: row.path, isFolder: isFolder(row.path)).map { choice in
            ActionItem(choice.name, picture: choice.icon) { [weak self] in self?.open(row, with: choice.url) }
        }
        let menu = NSMenu(groups: [choices.isEmpty ? [ActionItem("No App Found", isEnabled: false) {}] : choices])
        let frame = PopoverCenter.shared.frame
        MenuPresenter.onRunLoop { menu.popUp(positioning: menu.items.first, at: NSPoint(x: frame.midX, y: frame.midY), in: nil) }
    }
}

/// Icons and apps by the kind of file. The file itself is not touched, so a slow drive cannot hold up the list.
@MainActor enum FileKind {
    struct Choice: Identifiable { let name: String; let url: URL; let icon: NSImage; var id: URL { url } }
    private static var icons: [String: NSImage] = [:]
    private static var choices: [String: [Choice]] = [:]

    private static func key(_ path: String, _ isFolder: Bool) -> String { isFolder ? "/" : URL(filePath: path).pathExtension.lowercased() }
    private static func type(_ key: String) -> UTType {
        key == "/" ? .folder : key.isEmpty ? .plainText : UTType(filenameExtension: key) ?? .data
    }

    /// Terminal tells the folder it is in, and a folder without an ending looks like a file by its name.
    static func icon(for path: String, isFolder: Bool) -> NSImage {
        let key = key(path, isFolder)
        if let icon = icons[key] { return icon }
        let icon = NSWorkspace.shared.icon(for: type(key))
        icons[key] = icon
        return icon
    }

    static func apps(for path: String, isFolder: Bool) -> [Choice] {
        let key = key(path, isFolder)
        if let known = choices[key] { return known }
        let found = NSWorkspace.shared.urlsForApplications(toOpen: type(key)).prefix(12).map { url in
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            return Choice(name: AppStore.name(of: url), url: url, icon: icon)
        }
        choices[key] = found
        return found
    }
}

/// The words of the page.
enum ContinueText {
    private static let english = Locale(identifier: "en_US")

    static func reason(_ row: ContinueRow) -> String {
        if row.isMissing { return "Not found" }
        switch row.reason {
        case .open(let place): return place.desktop.map { "Open on Desktop \($0)" } ?? "Open in full screen"
        case .goesWith(let name): return "Goes with \(name)"
        case .usual(.daily): return "Usually around now"
        case .usual(.weekly): return "Usually on \(Date.now.formatted(.dateTime.weekday(.wide).locale(english)))s"
        case .recent(let date): return ago(date)
        case .arrived(let date, let folder): return "\(ago(date)), \(folder)"
        case .none: return ""
        }
    }

    static func closed(_ folders: [String]) -> String? {
        guard !folders.isEmpty else { return nil }
        let names = folders.map { URL(filePath: $0).lastPathComponent }.joined(separator: " and ")
        return "UniBar has no access to \(names). Allow it under Files & Folders."
    }

    static func ago(_ date: Date) -> String {
        guard date.timeIntervalSinceNow < -60 else { return "Just now" }
        let text = date.formatted(Date.RelativeFormatStyle(presentation: .named, locale: english))
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func title(_ window: OtherWindow) -> String { window.title.isEmpty ? window.app : window.title }

    /// Where the window is, or for one that can be seen here, when it was used.
    static func detail(_ window: OtherWindow) -> String {
        guard window.isHere, window.count == 1 else { return place(window) }
        return window.isMinimized ? "Minimized" : window.last.map(ago) ?? ""
    }

    static func step(_ step: LineStep) -> String {
        switch step { case .open(let app): "Open \(app.name) first"; case .place(let app, let zone): "\(app.name): \(zone.title)" }
    }

    static func spoken(_ window: OtherWindow) -> String {
        [title(window), title(window) == window.app ? "" : window.app, detail(window)].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func place(_ window: OtherWindow) -> String {
        let place = window.isHere ? "" : window.place.desktop.map { "Desktop \($0)" } ?? "Full screen"
        return [window.count > 1 ? "\(window.count) windows" : "", place].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

extension ToggleMatch {
    /// With "on" or "off" in the text, the row says what Return does.
    var title: String {
        let name = switch toggle { case .darkMode: "Dark Mode"; case .mute: "Mute"; case .wifi: "Wi-Fi"; case .stageManager: "Stage Manager" }
        return wants.map { "Turn \(name) \($0 ? "On" : "Off")" } ?? name
    }
    var symbol: String {
        switch toggle { case .darkMode: "circle.lefthalf.filled"; case .mute: "speaker.slash"; case .wifi: "wifi"; case .stageManager: "squares.leading.rectangle" }
    }
}
