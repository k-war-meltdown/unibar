import AppKit
import ApplicationServices
import Observation
import UniformTypeIdentifiers

/// One open window of a regular app. The frame has its origin at the top left of the main display.
struct WindowInfo: Identifiable, Equatable, Sendable {
    let id: CGWindowID
    var pid: pid_t
    var title: String
    var frame: CGRect
    var isMinimized: Bool
    var isFullScreen: Bool
    var isStandard: Bool
    var display: CGDirectDisplayID
    var node: AXNode
}

/// What just happened to a window, for the stores that move or follow windows.
enum WindowEvent { case created(WindowInfo), moved(WindowInfo), resized(WindowInfo), renamed(WindowInfo), closed(CGWindowID) }

/// One window as the window server lists it. It says what is really on the screen now.
private struct ScreenWindow: Sendable {
    var id: CGWindowID
    var pid: pid_t
    var title: String
    var frame: CGRect
    var isUsable: Bool

    static func list(_ option: CGWindowListOption) -> [ScreenWindow] {
        let raw = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap { item in
            guard let id = item[kCGWindowNumber as String] as? CGWindowID, let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            let layer = item[kCGWindowLayer as String] as? Int ?? 0, alpha = item[kCGWindowAlpha as String] as? Double ?? 1
            return ScreenWindow(id: id, pid: pid, title: item[kCGWindowName as String] as? String ?? "", frame: frame,
                                isUsable: layer == 0 && alpha > 0 && frame.width >= 80 && frame.height >= 60)
        }
    }

    static func all() async -> [ScreenWindow] { await Task.detached(priority: .userInitiated) { list(.optionAll) }.value }
}

/// What is on the screen now: windows from front to back, and minimized windows that belong to another desktop.
private struct ScreenScan: Sendable {
    var onScreen: [CGWindowID] = []
    var elsewhere: Set<CGWindowID> = []

    static func make(minimized: [CGWindowID]) async -> ScreenScan {
        await Task.detached(priority: .userInitiated) {
            var scan = ScreenScan(onScreen: ScreenWindow.list(.optionOnScreenOnly).filter(\.isUsable).map(\.id))
            guard !minimized.isEmpty, let displays = PrivateCalls.displayDesktops() else { return scan }
            let current = Set(displays.compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int })
            for id in minimized {
                let desktops = PrivateCalls.desktops(showing: id)
                if !desktops.isEmpty, current.isDisjoint(with: desktops) { scan.elsewhere.insert(id) }
            }
            return scan
        }.value
    }
}

/// Every window on the current desktops, kept up to date by what the apps report. Nothing is asked again and again.
@MainActor @Observable final class WindowStore {
    let browserTabs = BrowserTabStore()
    private(set) var windows: [WindowInfo] = []
    /// The same windows without their place. The bar follows this list, so it rests while a window is only moved or resized.
    private(set) var rows: [WindowInfo] = []
    private(set) var activeID: CGWindowID?
    private(set) var recent: [CGWindowID] = []

    /// Everything one app reported within a tenth of a second.
    private struct Change {
        var isFull = false
        var readsFocus = false
        var isRepeat = false
        var created: Set<AXNode> = []
        var moved: Set<AXNode> = []
        var resized: Set<AXNode> = []
        var renamed: Set<AXNode> = []
        var destroyed: Set<AXNode> = []
    }

    @ObservationIgnored private var known: [pid_t: [AXWindowInfo]] = [:]
    @ObservationIgnored private var watches: [pid_t: AXWatch] = [:]
    @ObservationIgnored private var openers: [pid_t: Task<Void, Never>] = [:]
    @ObservationIgnored private var fresh: Set<pid_t> = []
    @ObservationIgnored private var subscribed: [pid_t: Set<AXNode>] = [:]
    @ObservationIgnored private var dockWatch: (pid: pid_t, watch: AXWatch)?
    @ObservationIgnored var missionControlClosed: () -> Void = {}
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var pending: [pid_t: Change] = [:]
    @ObservationIgnored private var needsScan = false
    /// Where a window was before its last change, for undoing a snap.
    @ObservationIgnored private(set) var frameBefore: [CGWindowID: CGRect] = [:]
    @ObservationIgnored private var scan = ScreenScan()
    /// The bar can lead macOS during a switch. Never use that prediction as a fresh window scan.
    private(set) var isPredicting = false
    @ObservationIgnored private var predictionTimeout: Task<Void, Never>?
    @ObservationIgnored private var seen: [CGWindowID: Int] = [:]
    @ObservationIgnored private var counter = 0
    @ObservationIgnored private var created: [CGWindowID] = []
    @ObservationIgnored private var closed: [CGWindowID] = []
    @ObservationIgnored private var intended: (id: CGWindowID, until: Date)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var handlers: [@MainActor (WindowEvent) -> Void] = []
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isFirstLook = true

    private static let appEvents = [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXWindowMovedNotification,
                                    kAXWindowResizedNotification, kAXTitleChangedNotification, kAXApplicationHiddenNotification,
                                    kAXApplicationShownNotification]
    private static let windowEvents = [kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification,
                                       kAXWindowDeminiaturizedNotification]

    init(settings: SettingsStore) {}

    // MARK: Start and stop

    func start() {
        guard !isOn else { return }
        isOn = true
        isFirstLook = true
        // didLaunchApplicationNotification does not report every app, so watch the list itself.
        observations = [
            NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
                Task { @MainActor in self?.appsChanged() }
            },
            NSWorkspace.shared.observe(\.frontmostApplication, options: [.initial]) { [weak self] _, _ in
                Task { @MainActor in self?.frontChanged() }
            },
        ]
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification) { $0.desktopChanged() }
        observe(.default, NSApplication.didChangeScreenParametersNotification) { $0.rescan() }
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        browserTabs.stop()
        scanGeneration += 1
        predictionTimeout?.cancel()
        isPredicting = false
        observations = []
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        worker?.cancel()
        worker = nil
        settling?.cancel()
        openers.values.forEach { $0.cancel() }
        openers = [:]
        watches.values.forEach { $0.stop() }
        watches = [:]
        dockWatch?.watch.stop()
        dockWatch = nil
        subscribed = [:]
        pending = [:]
        fresh = []
        created = []
        intended = nil
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (WindowStore) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }))
    }

    // MARK: What other parts use

    /// During the switch use the same validated windows as the desktop marks.
    /// The Accessibility cache alone can still contain invisible helper windows.
    func show(confirmed: Set<CGWindowID>) {
        scanGeneration += 1
        let place = Dictionary(recent.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        scan.onScreen = confirmed.sorted { (place[$0] ?? .max, $0) < (place[$1] ?? .max, $1) }
        scan.elsewhere = Set(known.values.flatMap { $0 }.compactMap(\.id)).subtracting(confirmed)
        predictionTimeout?.cancel()
        isPredicting = true
        predictionTimeout = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            self?.desktopChanged()
        }
        publish()
    }

    func windows(of pid: pid_t) -> [WindowInfo] { rows.filter { $0.pid == pid } }
    func windows(on display: CGDirectDisplayID) -> [WindowInfo] { rows.filter { $0.display == display } }
    /// Also for windows on other desktops, as far as their app has told about them.
    func title(of id: CGWindowID) -> String? { known.values.lazy.flatMap { $0 }.first { $0.id == id }?.title }
    func owner(of id: CGWindowID) -> pid_t? { known.first { $0.value.contains { $0.id == id } }?.key }
    func isInFront(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    func onEvent(_ handler: @escaping @MainActor (WindowEvent) -> Void) { handlers.append(handler) }

    func showTabPicker(in window: WindowInfo) {
        guard let picker = browserTabs.picker(in: window) else { return }
        UserChoice.made()
        Task {
            let client = AXClient.shared
            if window.isMinimized { await client.setFlag(window.node, kAXMinimizedAttribute, false) }
            await client.perform(window.node, kAXRaiseAction)
            await client.setFlag(window.node, kAXMainAttribute, true)
            _ = await client.bringForward(window.pid)
            _ = await client.press(picker)
        }
    }

    /// Only press the original control. A closed tab or window must never launch a replacement.
    func selectTab(_ tab: AXNode, in window: WindowInfo) {
        guard browserTabs.tabs(in: window).contains(tab) else { return }
        UserChoice.made()
        Task {
            let client = AXClient.shared
            if window.isMinimized { await client.setFlag(window.node, kAXMinimizedAttribute, false) }
            guard await client.press(tab) else { return }
            await client.perform(window.node, kAXRaiseAction)
            await client.setFlag(window.node, kAXMainAttribute, true)
            _ = await client.bringForward(window.pid)
        }
    }

    /// Shows the new order at once, so quick switches in a row are right even while the app is still coming forward.
    func focus(_ w: WindowInfo) {
        UserChoice.made()
        intended = (w.id, .now.addingTimeInterval(0.4))
        activate(w.id)
        let url = NSRunningApplication(processIdentifier: w.pid)?.bundleURL
        Task {
            let client = AXClient.shared
            if w.isMinimized { await client.setFlag(w.node, kAXMinimizedAttribute, false) }
            await client.perform(w.node, kAXRaiseAction)
            await client.setFlag(w.node, kAXMainAttribute, true)
            guard await !client.bringForward(w.pid), let url else { return }
            let setup = NSWorkspace.OpenConfiguration()
            setup.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: setup)
        }
    }

    func minimize(_ w: WindowInfo) { Task { await AXClient.shared.setFlag(w.node, kAXMinimizedAttribute, true) } }

    /// Presses the window's own close button, so the app can still ask to save.
    func close(_ w: WindowInfo) { Task { await AXClient.shared.close(w.node) } }
}

// MARK: Apps and events

extension WindowStore {
    private func appsChanged() {
        guard isOn, Permission.isGiven else { return }
        let running = NSWorkspace.shared.runningApplications
        let pids = Set(running.filter { $0.activationPolicy == .regular && $0 != .current }.map(\.processIdentifier))
        for pid in Set(known.keys).union(watches.keys) where !pids.contains(pid) { forget(pid) }
        for pid in pids where watches[pid] == nil { follow(pid, isNew: !isFirstLook) }
        isFirstLook = false
        followDock(running.first { $0.bundleIdentifier == "com.apple.dock" }?.processIdentifier)
    }

    private func follow(_ pid: pid_t, isNew: Bool) {
        if let app = NSRunningApplication(processIdentifier: pid) { browserTabs.follow(app) }
        let watch = AXWatch(pid: pid) { [weak self] name, node in self?.heard(name, node, pid) }
        watches[pid] = watch
        if isNew { fresh.insert(pid) }
        // An app that has just opened may not answer yet, so a new one is asked a few times.
        openers[pid] = Task { [weak self] in
            for delay in [0, 1, 3] {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                watch.add([await AXClient.shared.app(pid)], Self.appEvents)
                if Task.isCancelled { return }
                update(pid) { $0.isFull = true; $0.readsFocus = true }
            }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.fresh.remove(pid) }
        }
    }

    private func forget(_ pid: pid_t) {
        browserTabs.forget(pid)
        openers.removeValue(forKey: pid)?.cancel()
        watches.removeValue(forKey: pid)?.stop()
        closed += (known.removeValue(forKey: pid) ?? []).compactMap(\.id)
        subscribed[pid] = nil
        pending[pid] = nil
        fresh.remove(pid)
        rescan()
    }

    /// The Dock tells when Mission Control closes. Windows may be on another desktop then.
    private func followDock(_ pid: pid_t?) {
        guard dockWatch?.pid != pid else { return }
        dockWatch?.watch.stop()
        dockWatch = nil
        guard let pid else { return }
        let watch = AXWatch(pid: pid) { [weak self] _, _ in
            self?.rescan()
            self?.missionControlClosed()
        }
        dockWatch = (pid, watch)
        Task { watch.add([await AXClient.shared.app(pid)], ["AXExposeExit"]) }
    }

    private func frontChanged() {
        appsChanged()
        guard isOn, let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return }
        needsScan = true
        update(pid) { $0.readsFocus = true }
    }

    /// Shows what is known at once, then asks the apps again: they only list the windows of the desktop that is showing.
    func desktopChanged() {
        predictionTimeout?.cancel()
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let new = await ScreenScan.make(minimized: known.values.flatMap { $0 }.filter(\.isMinimized).compactMap(\.id))
            guard isOn, generation == scanGeneration else { return }
            scan = new
            isPredicting = false
            publish()
        }
        rescan()
        for pid in watches.keys { update(pid) { $0.isFull = true; $0.readsFocus = true } }
    }

    // MARK: Events

    private func heard(_ name: String, _ node: AXNode, _ pid: pid_t) {
        let isKnown = known[pid]?.contains { $0.node == node } ?? false
        switch name {
        case kAXWindowMovedNotification: if isKnown { update(pid) { $0.moved.insert(node) } }
        case kAXWindowResizedNotification: if isKnown { update(pid) { $0.resized.insert(node) } }
        case kAXTitleChangedNotification: if isKnown { update(pid) { $0.renamed.insert(node) } }
        case kAXFocusedWindowChangedNotification: update(pid) { $0.readsFocus = true }
        case kAXWindowCreatedNotification: update(pid) { $0.isFull = true; $0.readsFocus = true; $0.created.insert(node) }
        case kAXUIElementDestroyedNotification: update(pid) { $0.isFull = true; $0.readsFocus = true; $0.destroyed.insert(node) }
        default: update(pid) { $0.isFull = true; $0.readsFocus = true }
        }
    }

    private func update(_ pid: pid_t, _ edit: (inout Change) -> Void) {
        edit(&pending[pid, default: Change()])
        schedule()
    }

    private func rescan() {
        needsScan = true
        schedule()
    }

    /// Waits a tenth of a second, so many events cause one update.
    private func schedule() {
        guard isOn, worker == nil else { return }
        worker = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }

    private func flush() async {
        let batch = pending, looksAgain = needsScan || batch.values.contains { $0.isFull }
        pending = [:]
        needsScan = false
        var alive: Set<CGWindowID>?                 // one list of all windows is enough for all apps
        for (pid, change) in batch where watches[pid] != nil {
            if change.isFull { await readAll(pid, change, &alive) } else { await readSome(pid, change.moved.union(change.resized).union(change.renamed)) }
            if Task.isCancelled { return }
        }
        if looksAgain, !isPredicting {
            scanGeneration += 1
            let generation = scanGeneration
            let new = await ScreenScan.make(minimized: known.values.flatMap { $0 }.filter(\.isMinimized).compactMap(\.id))
            if Task.isCancelled { return }
            if generation == scanGeneration { scan = new }
        }
        publish()
        if let front = NSWorkspace.shared.frontmostApplication?.processIdentifier, looksAgain || batch[front]?.readsFocus == true {
            await readFocus(front, didReadAll: batch[front]?.isFull == true)
            if Task.isCancelled { return }
        }
        report(batch)
        settle(batch)
        worker = nil
        if needsScan || !pending.isEmpty { schedule() }
    }

    /// New and restored windows fade in, and some have no title or number in their first moment. Look once more when that is over.
    private func settle(_ batch: [pid_t: Change]) {
        let again = batch.filter { $0.value.isFull && !$0.value.isRepeat }
        guard !again.isEmpty else { return }
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            for (pid, change) in again where watches[pid] != nil && !change.created.isEmpty {
                update(pid) { new in
                    new.isRepeat = !new.isFull
                    new.isFull = true
                    new.readsFocus = true
                    new.created.formUnion(change.created)
                }
            }
            rescan()
        }
    }
}

// MARK: Reading and publishing

extension WindowStore {
    private func readAll(_ pid: pid_t, _ change: Change, _ listed: inout Set<CGWindowID>?) async {
        var list = await AXClient.shared.windows(pid)
        if list.contains(where: { $0.id == nil }) { list = Self.matched(list, pid, with: await ScreenWindow.all()) }
        list.removeAll { $0.id == nil || change.destroyed.contains($0.node) }
        let ids = Set(list.compactMap(\.id))
        let missing = (known[pid] ?? []).filter { !ids.contains($0.id ?? 0) }
        if !missing.isEmpty {
            // Apps leave out windows of other desktops. Those are kept; windows that no longer exist are closed.
            let alive: Set<CGWindowID>
            if let listed { alive = listed } else { alive = Set(await ScreenWindow.all().map(\.id)); listed = alive }
            let gone = missing.filter { change.destroyed.contains($0.node) || !alive.contains($0.id ?? 0) }
            closed += gone.compactMap(\.id)
            list += missing.filter { old in !old.isMinimized && !gone.contains { $0.id == old.id } }
        }
        guard !Task.isCancelled, let watch = watches[pid] else { return }
        known[pid] = list
        for window in list {
            guard let id = window.id, seen[id] == nil else { continue }
            counter += 1
            seen[id] = counter
            if fresh.contains(pid) || change.created.contains(window.node) { created.append(id) }
        }
        let nodes = Set(list.map(\.node)), new = nodes.subtracting(subscribed[pid] ?? [])
        if !new.isEmpty { watch.add(Array(new), Self.windowEvents) }
        subscribed[pid] = nodes
    }

    /// Moving, resizing and renaming only need the windows that changed.
    private func readSome(_ pid: pid_t, _ nodes: Set<AXNode>) async {
        for node in nodes {
            guard let new = await AXClient.shared.window(node) else { continue }
            guard let i = known[pid]?.firstIndex(where: { $0.node == node }), let old = known[pid]?[i] else { continue }
            if let id = old.id { frameBefore[id] = old.frame }
            known[pid]?[i] = new
            known[pid]?[i].id = old.id
        }
    }

    private func readFocus(_ pid: pid_t, didReadAll: Bool) async {
        guard watches[pid] != nil else { activate(nil); return }
        let client = AXClient.shared
        var found = await client.focusedWindow(pid)
        if found == nil, let main = await client.child(client.app(pid), kAXMainWindowAttribute) { found = await client.window(main) }
        guard !Task.isCancelled else { return }
        let node = found?.node
        let id = known[pid]?.first { $0.node == node }?.id
        if node != nil, id == nil, !didReadAll {       // a tab or window UniBar has not seen yet
            update(pid) { $0.isFull = true; $0.readsFocus = true }
            return
        }
        if let intended, intended.until > .now, intended.id != id {
            // The app has not caught up with the user's click yet. Ask again shortly.
            update(pid) { $0.readsFocus = true }
            return
        }
        intended = nil
        activate(windows.contains { $0.id == id } ? id : nil)
    }

    /// For the case that macOS does not tell the window number: same place, or else the same title.
    private static func matched(_ list: [AXWindowInfo], _ pid: pid_t, with screen: [ScreenWindow]) -> [AXWindowInfo] {
        var free = screen.filter { $0.pid == pid && $0.isUsable }
        var list = list
        for window in list { free.removeAll { $0.id == window.id } }
        for i in list.indices where list[i].id == nil {
            let window = list[i]
            let place = free.firstIndex { $0.frame == window.frame }
                ?? free.firstIndex { !window.title.isEmpty && $0.title == window.title }
            if let place { list[i].id = free.remove(at: place).id }
        }
        return list
    }

    // MARK: Publishing

    private func activate(_ id: CGWindowID?) {
        if activeID != id { activeID = id }
        guard let id, recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    private func info(_ window: AXWindowInfo, _ pid: pid_t, _ displays: [CGDirectDisplayID: CGRect]) -> WindowInfo? {
        guard let id = window.id else { return nil }
        func shared(_ frame: CGRect) -> CGFloat { let part = frame.intersection(window.frame); return part.isNull ? 0 : part.width * part.height }
        let best = displays.max { (shared($0.value), $1.key) < (shared($1.value), $0.key) }?.key ?? CGMainDisplayID()
        return WindowInfo(id: id, pid: pid, title: window.title, frame: window.frame, isMinimized: window.isMinimized,
                          isFullScreen: window.isFullScreen, isStandard: window.isStandard, display: best, node: window.node)
    }

    private static func displayFrames() -> [CGDirectDisplayID: CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
        return Dictionary(ids.prefix(Int(count)).map { ($0, CGDisplayBounds($0)) }) { first, _ in first }
    }

    private func publish() {
        let displays = Self.displayFrames(), onScreen = Set(scan.onScreen)
        var new: [WindowInfo] = []
        for (pid, list) in known {
            for window in list {
                guard let info = info(window, pid, displays) else { continue }
                if info.isMinimized ? !scan.elsewhere.contains(info.id) : onScreen.contains(info.id) { new.append(info) }
            }
        }
        new.sort { (seen[$0.id] ?? 0) < (seen[$1.id] ?? 0) }
        if new != windows { windows = new }
        for i in new.indices { new[i].frame = .zero }
        if new != rows { rows = new }
        browserTabs.sync(rows)
        let shown = Set(new.map(\.id)), listed = Set(recent)
        let late = scan.onScreen.filter { shown.contains($0) && !listed.contains($0) }
            + new.filter { $0.isMinimized && !listed.contains($0.id) }.map(\.id)
        if !late.isEmpty { recent += late }
        if let id = activeID, !shown.contains(id) { activeID = nil }
    }

    private func report(_ batch: [pid_t: Change]) {
        let displays = Self.displayFrames(), newIDs = Set(created), closedIDs = Set(closed)
        created = []
        closed = []
        var events: [WindowEvent] = []
        for (pid, list) in known {
            let change = batch[pid]
            for window in list {
                guard let id = window.id, let info = info(window, pid, displays) else { continue }
                if newIDs.contains(id) { events.append(.created(info)) }
                if change?.renamed.contains(window.node) == true { events.append(.renamed(info)) }
                // A resize from the left or the top also moves the window; only the resize counts then.
                if change?.resized.contains(window.node) == true {
                    events.append(.resized(info))
                } else if change?.moved.contains(window.node) == true { events.append(.moved(info)) }
            }
        }
        for id in closedIDs {
            seen[id] = nil
            frameBefore[id] = nil
            events.append(.closed(id))
        }
        if !closedIDs.isEmpty { recent.removeAll { closedIDs.contains($0) } }
        for event in events { handlers.forEach { $0(event) } }
    }
}

#if DEBUG
extension WindowStore {
    /// Shows examples, for drawings.
    func pretend(_ examples: [WindowInfo], active: CGWindowID?) {
        (windows, rows, activeID, recent) = (examples, examples, active, examples.map(\.id))
    }
}
#endif

/// Names and icons by process. macOS makes them anew each time it is asked, and the bar needs them often.
@MainActor enum AppFaces {
    private static var names: [pid_t: String] = [:]
    static func face(_ pid: pid_t) -> (name: String, icon: NSImage) {
        guard let app = NSRunningApplication(processIdentifier: pid) else { return (names[pid] ?? "App", NSWorkspace.shared.icon(for: .application)) }
        if names.count > 60 { names = [:] }
        let name = names[pid] ?? app.localizedName ?? "App"
        names[pid] = name
        return (name, AppState.shared.apps.icon(of: app))
    }
}

@MainActor extension WindowInfo {
    var appName: String { AppFaces.face(pid).name }
    var appIcon: NSImage { AppFaces.face(pid).icon }
    var shownTitle: String { title.isEmpty ? appName : title }
}
