import AppKit
import ApplicationServices
import Observation
import SwiftUI
import UniBarCore

/// Always knows the menus of the app in front.
@MainActor @Observable final class MenuController {
    private(set) var app: NSRunningApplication?
    private(set) var titles: [AXMenuLine] = []
    private(set) var problem: String?
    /// Kept commands that cannot be used now.
    private(set) var asleep: Set<KeptCommand> = []
    /// What the lines of kept commands are called now, where that has changed.
    private(set) var names: [KeptCommand: String] = [:]
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var checkingKept: Task<Void, Never>?
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var slideTarget: Int?
    @ObservationIgnored private var readAt = Date.distantPast

    init(settings: SettingsStore) { self.settings = settings }

    func start() {
        observation = NSWorkspace.shared.observe(\.menuBarOwningApplication, options: [.initial]) { [weak self] _, _ in
            Task { @MainActor in self?.appChanged() }
        }
    }
    func stop() { observation = nil; reading?.cancel(); checkingKept?.cancel(); opening?.cancel() }

    private func appChanged() {
        guard let new = NSWorkspace.shared.menuBarOwningApplication, new != .current else { return }
        if new != app { opening?.cancel() }
        problem = nil
        refresh(new)
    }

    /// An app that has just opened may have no menus yet, so this tries a few times.
    func refresh(_ new: NSRunningApplication? = nil) {
        if new == nil, !titles.isEmpty, readAt.timeIntervalSinceNow > -3 { return }          // the pointer went in and out
        readAt = .now
        reading?.cancel()
        guard let next = new ?? app else { return }
        guard Permission.isGiven else { app = next; titles = []; return }
        let pid = next.processIdentifier
        reading = Task {
            for delay in [0, 0.2, 0.5, 1, 2] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                let root = await AXClient.shared.app(pid)
                var lines: [AXMenuLine] = []
                if let bar = await AXClient.shared.child(root, kAXMenuBarAttribute) {
                    lines = await AXClient.shared.lines(ofMenu: bar).filter { !$0.title.isEmpty }
                }
                if Task.isCancelled { return }
                // The name and the menus change together, so the bar does not jump on every app switch.
                if !lines.isEmpty {
                    if app != next { app = next }
                    if titles != lines { titles = lines }
                    checkKept()
                    return
                }
                if app != next { app = next; titles = [] }
            }
        }
    }

    func run(_ line: AXMenuLine, _ path: [String]) {
        Task {
            if await AXClient.shared.press(line.node) { return }
            if let again = await find(path), await AXClient.shared.press(again.node) { return }
            problem = "\(app?.localizedName ?? "This app") did not accept “\(line.title)”."
        }
    }

    #if DEBUG
    /// Shows examples, for drawings.
    func pretend(_ app: NSRunningApplication, _ titles: [AXMenuLine]) { (self.app, self.titles) = (app, titles) }
    #endif

    // MARK: Commands in the bar

    private var id: String? { app.map { AppStore.id($0) } }
    /// The commands of the app in front that the user keeps in the bar.
    var kept: [KeptCommand] { titles.isEmpty ? [] : id.flatMap { settings.value.keptCommands[$0] } ?? [] }

    func name(_ command: KeptCommand) -> String { names[command] ?? command.title }

    /// `app` is nil for the one in front. A line that has another name now is still the same command.
    private func kept(_ path: [String], of app: String?) -> KeptCommand? {
        (app ?? id).flatMap { settings.value.keptCommands[$0] }?.first { command in
            command.path == path || command.path.dropLast() == path.dropLast() && names[command] == path.last
        }
    }
    func isKept(_ path: [String], of app: String? = nil) -> Bool { kept(path, of: app) != nil }
    func hasRoomToKeep(for app: String? = nil) -> Bool { (app ?? id).map { settings.value.keptCommands[$0]?.count ?? 0 < UniBarSettings.mostKept } ?? false }
    func toggleKept(_ path: [String], of other: String? = nil) {
        guard let owner = other ?? id else { return }
        if let command = kept(path, of: owner) {
            withAnimation(.bar) { settings.value.drop(command.path, of: owner) }
            return
        }
        let pid = owner == id ? app?.processIdentifier : NSRunningApplication.runningApplications(withBundleIdentifier: owner).first?.processIdentifier
        Task {
            var mark: String?
            if let pid, let lines = await lines(at: path.dropLast(), of: pid) { mark = await newMark(path.last ?? "", among: lines) }
            withAnimation(.bar) { settings.value.keep(path, mark: mark, of: owner) }
            checkKept()
        }
    }

    // MARK: Finding a line again

    /// macOS's name for the command, or its keys. Names that a tool gave by number change with every version of an app.
    private func mark(_ line: AXMenuLine, isID: Bool) async -> String? {
        if !isID { return line.character.flatMap { $0.isEmpty ? nil : "key:\($0)/\(line.modifiers)" } }
        guard !line.isSeparator, let id = await AXClient.shared.text(line.node, kAXIdentifierAttribute), !id.isEmpty, !id.hasPrefix("_NS:") else { return nil }
        return "id:" + id
    }
    private func marks(_ lines: [AXMenuLine], isID: Bool) async -> [String?] {
        var marks: [String?] = []
        for line in lines { marks.append(await mark(line, isID: isID)) }
        return marks
    }
    /// Only a mark that no other line of this menu has can tell the lines apart.
    private func newMark(_ title: String, among lines: [AXMenuLine]) async -> String? {
        guard let i = lines.firstIndex(where: { $0.title == title }) else { return nil }
        for isID in [true, false] {
            let marks = await marks(lines, isID: isID)
            if let mark = marks[i], marks.count(where: { $0 == mark }) == 1 { return mark }
        }
        return nil
    }

    private func find(_ command: KeptCommand) async -> AXMenuLine? {
        guard let pid = app?.processIdentifier, let lines = await lines(at: command.path.dropLast(), of: pid) else { return nil }
        // Looking up the marks takes a request for each line, so only when the title is gone.
        let isGone = !lines.contains { $0.title == command.title }
        let marks = isGone ? await marks(lines, isID: command.mark?.hasPrefix("id:") == true) : lines.map { _ in nil }
        return command.place(in: Array(zip(lines.map(\.title), marks))).map { lines[$0] }
    }

    /// The lines of the menu at the end of this way.
    private func lines(at path: ArraySlice<String>, of pid: pid_t) async -> [AXMenuLine]? {
        guard let bar = await AXClient.shared.child(AXClient.shared.app(pid), kAXMenuBarAttribute) else { return nil }
        var lines = await AXClient.shared.lines(ofMenu: bar)
        for title in path {
            guard let next = lines.first(where: { $0.title == title })?.submenu else { return nil }
            lines = await AXClient.shared.lines(ofMenu: next)
        }
        return lines
    }

    /// Looks up the real line each time, because apps build their menus again and again.
    func run(_ command: KeptCommand) {
        Task {
            guard let line = await find(command), line.isEnabled else { checkKept(); NSSound.beep(); return }
            if await AXClient.shared.press(line.node) { checkKept(after: 0.5); return }
            problem = "\(app?.localizedName ?? "This app") did not accept “\(command.title)”."
        }
    }

    /// Dims the ones that cannot be used now. Asked when the app comes forward and when the pointer is on the menus.
    private func checkKept(after delay: Double = 0) {
        checkingKept?.cancel()
        let commands = kept
        guard !commands.isEmpty else { if !asleep.isEmpty { asleep = [] }; return }
        checkingKept = Task {
            try? await Task.sleep(for: .seconds(delay))
            var new: Set<KeptCommand> = [], called = names
            for command in commands {
                let line = await find(command)
                if line?.isEnabled != true { new.insert(command) }
                if let line { called[command] = line.title == command.title ? nil : line.title }
            }
            guard !Task.isCancelled else { return }
            if new != asleep { asleep = new }
            if called != names { withAnimation(.bar) { names = called } }
        }
    }

    /// Finds a line again by its titles, for menus the app has rebuilt in the meantime.
    func find(_ path: [String]) async -> AXMenuLine? {
        guard let pid = app?.processIdentifier, !path.isEmpty else { return nil }
        return await lines(at: path.dropLast(), of: pid)?.first { $0.title == path.last }
    }

    func openOwnMenu(_ line: AXMenuLine) { problem = nil; Task { _ = await AXClient.shared.press(line.node) } }
    func forgetProblem() { problem = nil }

    func menu(for line: AXMenuLine) -> MirroredMenu? {
        line.submenu.map { source in
            MirroredMenu(title: line.title, source: source, path: [line.title], options: { [weak self] in self?.offer($0, $1) },
                         run: { [weak self] in self?.run($0, $1) })
        }
    }

    /// A right click on a command asks what to do with it.
    private func offer(_ line: AXMenuLine, _ path: [String]) {
        let menu = NSMenu(groups: [[ActionItem(line.title) { [weak self] in self?.run(line, path) }], [ItemMenu.keep(path, self)]])
        MenuPresenter.onRunLoop { menu.popUp(positioning: menu.items.last, at: NSEvent.mouseLocation, in: nil) }
    }

    /// The "more menus" button comes after the last title, and takes part like one.
    private func anchor(_ index: Int, _ prefix: String) -> Anchor? {
        ItemRegistry.shared.entries["\(prefix)\(index == titles.count ? "menus-more" : "menu-\(index)")"]?.anchor
    }

    /// Opens title number `index`. The pointer on another title, or an arrow key, switches to that menu.
    func open(_ index: Int, prefix: String) {
        guard let anchor = anchor(index, prefix) else { return }
        opening?.cancel()
        if index == titles.count { presentMore(prefix, above: anchor); return }
        guard titles.indices.contains(index), let menu = menu(for: titles[index]) else { return }
        BarLock.shared.openItem = ObjectIdentifier(anchor)           // the title lights up at once, also when the app takes its time
        let owner = app, press = CatcherView.lastPress
        opening = Task { [weak self] in
            let loading = Task { await menu.load() }
            for _ in 0..<30 where !menu.isLoaded && !Task.isCancelled { try? await Task.sleep(for: .milliseconds(10)) }
            guard !Task.isCancelled, let self, app == owner, press == CatcherView.lastPress,
                  self.anchor(index, prefix) === anchor, anchor.screen != nil, BarLock.shared.openItem == ObjectIdentifier(anchor) else {
                loading.cancel()
                if BarLock.shared.openItem == ObjectIdentifier(anchor), !Task.isCancelled || self?.opening?.isCancelled == true {
                    BarLock.shared.openItem = nil
                }
                return
            }
            opening = nil
            present(menu, index, prefix, above: anchor)
        }
    }

    /// The titles that do not fit in the bar.
    private func presentMore(_ prefix: String, above anchor: Anchor) {
        let folded = titles.indices.filter { self.anchor($0, prefix) == nil }
        let menu = NSMenu(groups: [folded.compactMap { i in self.menu(for: titles[i]).map { .item(titles[i].title, $0) } }])
        slideTarget = nil
        let next = follow(menu, titles.count, prefix)
        MenuPresenter.pop(menu, above: anchor, whileOpen: next, closed: { [weak self] in
            if let self, let target = slideTarget { open(target, prefix: prefix) }
        })
    }

    /// Looks for the pointer on another title and for arrow keys while `menu` is open.
    private func follow(_ menu: NSMenu, _ index: Int, _ prefix: String) -> () -> Void {
        let opened = NSEvent.mouseLocation, keys = ArrowKeys()
        return { [weak self] in
            guard let self, slideTarget == nil else { return }
            let pointer = NSEvent.mouseLocation, shown = (0...titles.count).filter { self.anchor($0, prefix) != nil }
            // Only a pointer that has moved chooses a menu. Otherwise a menu opened with the keyboard would jump to it.
            var target = pointer == opened ? nil : shown.first { $0 != index && self.anchor($0, prefix)?.touchFrame.contains(pointer) == true }
            // An arrow key that has just opened or closed a submenu has done its work.
            if let key = keys.pressed(), target == nil, let place = shown.firstIndex(of: index),
               MirroredMenu.submenuChangedAt.timeIntervalSinceNow < -0.15 {
                let marked = MirroredMenu.marked(in: menu)
                target = MenuStep.next(key, from: place, of: shown.count, opensSubmenu: marked.opensSubmenu, isInSubmenu: marked.isInSubmenu).map { shown[$0] }
            }
            guard let target else { return }
            slideTarget = target
            menu.cancelTrackingWithoutAnimation()
        }
    }

    /// A menu that opens before its lines are there is placed for a single line. It opens once more when they have come.
    private func present(_ menu: MirroredMenu, _ index: Int, _ prefix: String, above anchor: Anchor) {
        let wasEmpty = !menu.isLoaded
        var hasGrown = false
        slideTarget = nil
        let next = follow(menu, index, prefix)
        MenuPresenter.pop(menu, above: anchor, whileOpen: { [weak self] in
            next()
            if wasEmpty, menu.isLoaded, self?.slideTarget == nil, !hasGrown {
                hasGrown = true
                menu.cancelTrackingWithoutAnimation()
            }
        }, closed: { [weak self] in
            guard let self else { return }
            if let target = slideTarget { open(target, prefix: prefix) } else if hasGrown { present(menu, index, prefix, above: anchor) }
        })
    }
}

/// Left and right while a menu is open. macOS hands these keys to nobody then, so the keyboard itself is asked.
@MainActor private final class ArrowKeys {
    private var held = ArrowKeys.down()
    private static func down() -> Set<CGKeyCode> { Set([123, 124].filter { CGEventSource.keyState(.combinedSessionState, key: $0) }) }

    /// Each press counts once, and a key that was down already when the menu opened does not count.
    func pressed() -> ArrowKey? {
        let now = Self.down(), new = now.subtracting(held)
        held = now
        return new.contains(124) ? .right : new.contains(123) ? .left : nil
    }
}
