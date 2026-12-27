import AppKit
import Observation
import SwiftUI
import UniBarCore

/// An app that a desktop shows in the bar.
struct DesktopApp: Identifiable, Equatable {
    let id: String
    let pid: pid_t
    let name: String
}

/// Learns which windows and files the user works on, and knows the windows on other desktops.
/// It keeps paths, titles, apps and times on this Mac. It never opens a file.
@MainActor @Observable final class WorkStore {
    /// Something that went wrong with the user's last choice. The launcher shows it.
    var notice: String?
    /// Windows on desktops that do not show now.
    private(set) var others: [OtherWindow] = []
    /// The apps with windows on each desktop, by macOS's number for it. The bar follows this list, so it rests while only a title changes.
    private(set) var desktopApps: [Int: [DesktopApp]] = [:]
    /// The hover list and counts share the same membership as the bar icons.
    private(set) var desktopWindows: [Int: [OtherWindow]] = [:]

    @ObservationIgnored private(set) var history = WorkHistory()
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let windows: WindowStore
    @ObservationIgnored private let desktops: DesktopStore
    @ObservationIgnored private let disk = HistoryFile(url: WorkHistory.standard)

    /// The file and the title of each window, also of those on other desktops.
    @ObservationIgnored private var files: [CGWindowID: String] = [:]
    @ObservationIgnored private var titles: [CGWindowID: String] = [:]
    /// Windows to ask again although their title is the same.
    @ObservationIgnored private var stale: Set<CGWindowID> = []
    /// The title a window had when its file was read.
    @ObservationIgnored private var readTitles: [CGWindowID: String] = [:]
    @ObservationIgnored private var nodes: [CGWindowID: AXNode] = [:]
    @ObservationIgnored private var owners: [Int: pid_t] = [:]
    /// The app of each window, because it can have quit when its last window tells that it is closed.
    @ObservationIgnored private var faces: [CGWindowID: (id: String, name: String)] = [:]
    /// How long each window was in front altogether, and until when.
    @ObservationIgnored private var used: [CGWindowID: (seconds: Double, last: Date)] = [:]
    @ObservationIgnored private var frontSince: (id: CGWindowID, date: Date)?
    /// Open windows that were noted as closed when UniBar stopped, in case the Mac goes off. After an unlock they are open again.
    @ObservationIgnored private var parked: Set<String> = []
    @ObservationIgnored private var missing: Set<String> = []
    @ObservationIgnored private var folders: Set<String> = []

    @ObservationIgnored private var tracker = WorkTracker()
    /// Windows that have just lost the front and are asked once more.
    @ObservationIgnored private var leaving: [Int: WorkTracker.Leaving] = [:]
    @ObservationIgnored private var leavingCount = 0
    @ObservationIgnored private var saveWatch: SaveWatch?

    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isFollowing = false
    @ObservationIgnored private var waiting: Set<CGWindowID> = []
    @ObservationIgnored private var tries: [CGWindowID: Int] = [:]
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var refreshes = 0
    @ObservationIgnored private var looks = 0
    @ObservationIgnored private var prunedAt = Date.distantPast
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(settings: SettingsStore, windows: WindowStore, desktops: DesktopStore) {
        self.settings = settings
        self.windows = windows
        self.desktops = desktops
        windows.missionControlClosed = { [weak self] in
            Task { await self?.lookElsewhere() }
        }
        windows.onEvent { [weak self] event in if case .closed(let id) = event { self?.forget(window: id) } }
    }

    // MARK: Start and stop

    func start() {
        guard !isOn else { return }
        isOn = true
        let center = NSWorkspace.shared.notificationCenter
        // The first three can also change which files there are.
        let names = [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didHideApplicationNotification, NSWorkspace.didUnhideApplicationNotification]
        for (i, name) in names.enumerated() {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { Task { if i < 3, self.isReading { await self.refresh() } else { await self.lookElsewhere() } } } }
            })
        }
        follow()
        look()
        if !isReading { Task { await lookElsewhere() } }
    }

    /// The screen is locked or asleep, or UniBar quits. The work until now counts.
    func stop() {
        guard isOn else { return }
        isOn = false
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        UserChoice.made()
        pause(counts: true)
    }

    private func resume() {
        guard !isReading else { return }
        isReading = true
        if !isLoaded {
            history = disk.load()
            isLoaded = true
        }
        history.windows.removeAll { parked.contains($0.id) }
        parked = []
        Self.knownBrowsers = nil   // a browser can be new
        prune()
        stale = Set(titles.keys)   // ask every window again: much can have happened meanwhile
        Task { await refresh() }
    }

    private func pause(counts: Bool) {
        guard isReading else { return }
        isReading = false
        let spans = leaving.values.flatMap { $0.end(.noAnswer) } + tracker.stop(at: .now)
        leaving = [:]
        saveWatch = nil
        leaveFront()
        if counts { note(spans); park() }
        worker?.cancel()
        worker = nil
        waiting = []
        tries = [:]
        saving?.cancel()
        saving = nil
        if counts { disk.saveNow(history) }
    }

    // MARK: Following the windows

    private func follow() {
        guard isOn, !isFollowing else { return }
        isFollowing = true
        let rows = windows.rows, displays = desktops.displays, predicting = windows.isPredicting
        withObservationTracking { _ = (windows.rows, windows.activeID, windows.isPredicting, settings.value.showContinue, desktops.displays) } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.isFollowing = false
                self.follow()
                self.look()
                if predicting || rows != self.windows.rows || displays != self.desktops.displays { self.readDesktops() }
            }
        }
    }

    /// Compares the windows with what is known. Only windows that are new, renamed or have just come to the front are asked.
    private func look() {
        guard isOn else { return }
        if settings.value.showContinue && Permission.isGiven { resume() } else { switchOff(); return }
        let front = windows.activeID
        if frontSince?.id != front {
            leaveFront()
            frontSince = front.map { ($0, .now) }
        }
        if front.map(Int.init) != tracker.window {
            if let left = tracker.activate(front.map(Int.init), at: .now) { close(left) }
            saveWatch = nil
            if let front { waiting.insert(front) }
        }
        for window in windows.windows where titles[window.id] != window.title || stale.contains(window.id) {
            titles[window.id] = window.title
            stale.remove(window.id)
            if faces[window.id] == nil { faces[window.id] = NewsStore.id(window.pid).map { ($0, window.appName) } }
            waiting.insert(window.id)
        }
        work()
    }

    private func work() {
        guard isReading, !waiting.isEmpty, worker == nil else { return }
        worker = Task { [weak self] in
            while let self, !Task.isCancelled, let id = self.waiting.popFirst() { await self.read(id) }
            if !Task.isCancelled { self?.worker = nil }
        }
    }

    /// Off means that nothing is read or written, and that nothing stays in memory.
    private func switchOff() {
        pause(counts: false)
        guard isLoaded, !settings.value.showContinue else { return }
        isLoaded = false
        history = WorkHistory()
        (files, readTitles, nodes, faces, used) = ([:], [:], [:], [:], [:])
    }

    private func read(_ id: CGWindowID) async {
        guard let window = windows.windows.first(where: { $0.id == id }), let app = Self.app(window.pid) else {
            stale.insert(id)                    // its desktop was left. It is asked when it shows again.
            return
        }
        let title = window.title, old = files[id]
        nodes[id] = window.node
        let (answer, isOldGone) = await ask(window.node, app: app, before: old)
        guard !Task.isCancelled, isReading else { return }
        guard files[id] == old else { waiting.insert(id); return }       // read from another place meanwhile
        if answer == .noAnswer { askAgain(id); return }
        tries[id] = nil
        let hasNewTitle = readTitles[id].map { $0 != title } ?? false
        readTitles[id] = title
        note(tracker.read(Int(id), answer, hasNewTitle: hasNewTitle, at: .now))
        if case .file(let file) = answer, file.path != old {
            if let old, isOldGone { _ = history.rename(old, to: file.path, identity: file.identity, settings: &settings.value) }
            files[id] = file.path
        } else if answer == .noFile { files[id] = nil }
        followSaves()
    }

    private static func app(_ pid: pid_t) -> String? { NSRunningApplication(processIdentifier: pid).map { AppStore.id($0) } }

    private func ask(_ node: AXNode, app: String, before old: String?) async -> (answer: WindowAnswer, isOldGone: Bool) {
        switch await AXClient.shared.document(node) {
        case .noAnswer: return (.noAnswer, false)
        case .none: return (.noFile, false)
        case .address(let address):
            guard let path = WorkHistory.path(from: address, app: app, home: Self.home) else { return (.noFile, false) }
            let facts = await FileFacts.read(path, before: old)
            return (.file(SeenFile(path: facts.path ?? path, app: app, identity: facts.identity)), facts.isOldGone)
        }
    }

    /// A busy app does not answer in time. It is asked again a few times, and until then nothing changes.
    private func askAgain(_ id: CGWindowID) {
        let count = tries[id, default: 0], delays = [1, 3, 10]
        guard count < delays.count else { tries[id] = nil; return }
        tries[id] = count + 1
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(delays[count]))
            guard let self, isReading, tries[id] != nil else { return }
            waiting.insert(id)
            work()
        }
    }

    /// Two files can have the same title, so the window is asked once more before its time counts.
    private func close(_ left: WorkTracker.Leaving) {
        let id = CGWindowID(left.window)
        guard let node = nodes[id] else { note(left.end(.noAnswer)); return }
        leavingCount += 1
        let number = leavingCount
        leaving[number] = left
        Task {
            let answer = await ask(node, app: left.file.app, before: nil).answer
            guard leaving.removeValue(forKey: number) != nil else { return }      // UniBar has stopped, and the use has counted
            note(left.end(answer))
            if case .file(let file) = answer, files[id] != nil { files[id] = file.path }
        }
    }

    /// Looks at the open file in front, for the launcher: its window can show another file under the same title.
    func confirmFront() async {
        if isReading, let front = tracker.window { await read(CGWindowID(front)) }
    }

    /// Saving often writes a new file. Its number is needed to recognize the file when it gets a new name.
    private func followSaves() {
        guard saveWatch?.path != tracker.path else { return }
        saveWatch = tracker.path.flatMap { path in
            SaveWatch(path) { [weak self] in
                Task {
                    let identity = await FileFacts.read(path, before: nil).identity
                    self?.tracker.saved(path, identity: identity)
                }
            }
        }
    }

    private static let home = URL.homeDirectory.path(percentEncoded: false).hasSuffix("/")
        ? String(URL.homeDirectory.path(percentEncoded: false).dropLast()) : URL.homeDirectory.path(percentEncoded: false)

    private func note(_ spans: [WorkSpan]) {
        let spans = spans.filter { !settings.value.continueSkips.contains($0.file.app) }
        guard !spans.isEmpty else { return }
        for span in spans {
            history.note(span.file.path, app: span.file.app, identity: span.file.identity, from: span.start, to: span.end)
        }
        if prunedAt.timeIntervalSinceNow < -86400 { prune() }
        save()
    }

    /// The window in front has been there until now.
    private func leaveFront() {
        guard let front = frontSince else { return }
        used[front.id] = ((used[front.id]?.seconds ?? 0) + max(0, -front.date.timeIntervalSinceNow), .now)
        frontSince = nil
    }

    /// Remembers a window without a file. Returns its name in the history.
    private func remember(_ id: CGWindowID) -> String? {
        guard settings.value.remembersWindows, files[id] == nil, let face = faces[id], !settings.value.continueSkips.contains(face.id),
              !Self.browsers().contains(face.id), let title = titles[id].flatMap({ WindowName.remembered($0, app: face.name) }), let use = used[id] else { return nil }
        history.close(title, app: face.id, name: face.name, used: use.seconds, last: use.last)
        return "\(face.id)/\(title)"
    }
    /// Every app that can open web pages. Not all of them say which window is private, so their titles are never kept.
    private static func browsers() -> Set<String> {
        if let known = knownBrowsers { return known }
        let found = URL(string: "https://example.com").map { NSWorkspace.shared.urlsForApplications(toOpen: $0) } ?? []
        let ids = Set(found.compactMap { Bundle(url: $0)?.bundleIdentifier })
        knownBrowsers = ids
        return ids
    }
    private static var knownBrowsers: Set<String>?

    private func park() { parked = Set(used.keys.compactMap(remember)) }

    private func forget(window id: CGWindowID) {
        if frontSince?.id == id { leaveFront() }
        if isReading, remember(id) != nil { save() }
        (faces[id], used[id]) = (nil, nil)
        files[id] = nil
        titles[id] = nil
        stale.remove(id)
        readTitles[id] = nil
        nodes[id] = nil
        tries[id] = nil
        if owners.removeValue(forKey: Int(id)) != nil {
            others.removeAll { $0.id == Int(id) }
            readDesktops()
        }
    }

    private func prune() {
        prunedAt = .now
        history.prune(now: .now, keeping: Set(settings.value.continuePinned))
    }

    private func save() {
        guard isLoaded else { return }          // what was never read must not be written over
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            disk.save(history)
        }
    }

    /// Also forgets pinned and hidden files, because their names are kept too.
    func forgetEverything() {
        _ = tracker.stop(at: .now)
        leaving = [:]
        history = WorkHistory()
        settings.value.continuePinned = []
        settings.value.continueHidden = []
        settings.value.recents = []
        settings.value.launchCounts = [:]
        saving?.cancel()
        disk.saveNow(history)
        (used, frontSince) = ([:], nil)
        look()                                  // the file in front starts again from now
    }

    func forget(_ window: ClosedWindow) {
        history.windows.removeAll { $0.id == window.id }
        save()
    }
    func bringBack(_ window: ClosedWindow) {
        history.windows.append(window)
        save()
    }

    /// Titles of closed windows only. Files stay.
    func forgetWindows() {
        // Without the permission, or with Continue off, the history is only on the disk.
        var all = isLoaded ? history : disk.load()
        all.windows = []
        if isLoaded { history = all }
        disk.saveNow(all)
    }

    /// Nothing of this app is remembered from now on. Returns the way back.
    func skip(_ app: String) -> @MainActor () -> Void {
        let before = history
        settings.value.continueSkips.append(app)
        history.forget(app: app)
        save()
        return { [weak self] in
            guard let self else { return }
            settings.value.continueSkips.removeAll { $0 == app }
            history = before
            save()
        }
    }

}

// MARK: What the launcher and the bar show

extension WorkStore {

    /// What is going on now. The list is ranked again each time, because times and habits change by themselves.
    func context(front: String?) -> ContinueContext {
        var context = ContinueContext(now: .now, calendar: .current)
        context.frontApp = front
        context.frontWindow = windows.activeID.map(Int.init)
        context.frontFile = tracker.path ?? tracker.window.flatMap { files[CGWindowID($0)] }
        context.visible = Set(windows.windows.filter { !$0.isMinimized }.compactMap { files[$0.id] })
        context.elsewhere = Dictionary(others.compactMap { other in other.file.map { ($0, other.place) } }) { first, _ in first }
        context.pinned = settings.value.continuePinned
        context.hidden = Set(settings.value.continueHidden)
        context.exists = { [missing] in !missing.contains($0) }
        return context
    }

    var recent: [Int] { windows.recent.map(Int.init) }

    /// The windows on the desktops that show now. Their places do not matter here, so nothing is drawn again while one moves.
    var here: [OtherWindow] {
        windows.rows.map { window in
            let entry = desktops.displays.first { $0.display == window.display } ?? desktops.displays.first
            let place = WindowPlace(space: entry?.currentID ?? 0, display: window.display, desktop: desktops.current(on: window.display).map { $0 + 1 })
            var new = OtherWindow(id: Int(window.id), title: window.title, app: window.appName, place: place, file: files[window.id])
            (new.appID, new.isHere, new.isMinimized, new.last) = (NewsStore.id(window.pid), true, window.isMinimized, used[window.id]?.last)
            return new
        }
    }
    var all: [OtherWindow] {
        let local = here, ids = Set(local.map(\.id))
        return local + others.filter { !ids.contains($0.id) }
    }

    func icon(of window: OtherWindow) -> NSImage {
        let pid = owners[window.id] ?? windows.windows.first { Int($0.id) == window.id }?.pid
            ?? window.appID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier }
        return pid.map { AppFaces.face($0).icon } ?? NSWorkspace.shared.icon(for: .application)
    }

    /// Looks again which files and which windows there are. The windows come first, because a sleeping drive can take a while.
    func refresh() async {
        guard isReading else { return }
        refreshes += 1
        let mine = refreshes
        let paths = history.files.map(\.path) + settings.value.continuePinned
        async let gone = FileFacts.look(at: paths)
        await lookElsewhere()
        let look = await gone
        if isReading, mine == refreshes { (missing, folders) = look }
    }

    /// Reads which windows are on other desktops. The switcher and the desktops need that also while Continue is off.
    func lookElsewhere() async {
        guard isOn, Permission.isGiven else { return }
        looks += 1
        let mine = looks
        desktops.reload()
        let snapshot = desktops.displays
        let places = desktops.windowPlaces
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isHidden && $0 != .current }
        let names = Dictionary(apps.map { ($0.processIdentifier, (AppStore.id($0), $0.localizedName ?? "App")) }) { first, _ in first }
        let showing = Set(desktops.displays.map(\.currentID))
        let windows = await DesktopStore.elsewhere(names: names, places: places, showing: showing)
        if isOn, mine == looks, snapshot == desktops.displays { publish(windows) }
    }

    func isFolder(_ path: String) -> Bool { folders.contains(path) }

    private func publish(_ windows: [(window: OtherWindow, pid: pid_t)]) {
        owners = Dictionary(windows.map { ($0.window.id, $0.pid) }) { first, _ in first }
        let new = windows.map { entry in
            var window = entry.window
            let id = CGWindowID(window.id)
            if let title = titles[id] ?? self.windows.title(of: id), !title.isEmpty { window.title = title }
            (window.file, window.last) = (files[id], used[id]?.last)
            return window
        }
        if new != others { others = new }
        readDesktops()
    }

    /// The Accessibility cache also contains dormant windows. Only include live rows
    /// and windows from the filtered off-screen scan, never the entire cache.
    private func readDesktops() {
        guard isOn, !windows.isPredicting else { return }
        var pids = owners
        for row in windows.rows { pids[Int(row.id)] = row.pid }
        var apps: [String: DesktopApp] = [:], ids: [pid_t: String] = [:]
        for pid in Set(pids.values) {
            guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular, !app.isHidden else { continue }
            let id = AppStore.id(app)
            ids[pid] = id
            apps[id] = DesktopApp(id: id, pid: pid, name: app.localizedName ?? "App")
        }
        let candidates = all.filter { pids[$0.id].flatMap { ids[$0] } != nil }
        let memberships = Dictionary(uniqueKeysWithValues: pids.keys.map { ($0, PrivateCalls.desktops(showing: CGWindowID($0))) })
        let grouped = OtherWindows.byDesktop(candidates, memberships: memberships, places: desktops.windowPlaces,
                                              showing: Set(desktops.displays.map(\.currentID)))
        if grouped != desktopWindows { desktopWindows = grouped }
        let found = grouped.flatMap { space, rows in
            rows.compactMap { row -> DesktopFaces.Window? in
                guard let pid = pids[row.id], let id = ids[pid] else { return nil }
                return DesktopFaces.Window(id: row.id, space: space, app: id)
            }
        }
        let new = DesktopFaces.apps(found).mapValues { $0.compactMap { apps[$0] } }
        if new != desktopApps { withAnimation(.bar) { desktopApps = new } }
    }

    #if DEBUG
    func pretend(_ desktops: [Int: [DesktopApp]]) { desktopApps = desktops }
    /// Shows an example while the block runs. Nothing is read, learned or saved meanwhile.
    func pretend(_ example: WorkHistory, _ windows: [OtherWindow], _ block: () async -> Void) async {
        let real = (history, others, missing, isOn, isReading)
        saving?.cancel()
        (history, others, missing, isOn, isReading) = (example, windows, [], false, false)
        await block()
        (history, others, missing, isOn, isReading) = real
        follow()
        look()
        save()
    }
    #endif

}

// MARK: Opening

extension WorkStore {

    /// Checks a file right before it is opened. A missing one leaves the list.
    func isThere(_ path: String) async -> Bool {
        if await FileFacts.look(at: [path]).missing.isEmpty { missing.remove(path); return true }
        missing.insert(path)
        return false
    }

    /// Opens a file in the app that used it last, or goes to the window that shows it. Returns what went wrong.
    func open(_ path: String, app: String?) async -> String? {
        if let window = others.first(where: { $0.file == path }) { return await go(to: window) }
        let url = URL(filePath: path), workspace = NSWorkspace.shared
        guard let place = app.flatMap({ workspace.urlForApplication(withBundleIdentifier: $0) }) ?? workspace.urlForApplication(toOpen: url) else {
            return "No app on this Mac opens “\(url.lastPathComponent)”."
        }
        return await open(url, with: place)
    }

    func open(_ url: URL, with app: URL) async -> String? {
        UserChoice.made()
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
            return nil
        } catch { return "“\(url.lastPathComponent)” could not be opened. \(error.localizedDescription)" }
    }

    /// Opens the app of a window that is closed, or brings it forward.
    func reopen(_ window: ClosedWindow) async -> String? {
        UserChoice.made()
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: window.app) else { return "\(window.name) is no longer on this Mac." }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: place, configuration: setup)
            return nil
        } catch { return "\(window.name) could not be opened. \(error.localizedDescription)" }
    }

    /// Goes to the desktop of a window and brings the window forward. Returns what went wrong.
    func go(to window: OtherWindow, onSelectedDesktop: Bool = false) async -> String? {
        // A window assigned to every desktop can also be here. An explicit desktop choice takes precedence.
        if !onSelectedDesktop, let here = windows.windows.first(where: { Int($0.id) == window.id }) { windows.focus(here); return nil }
        UserChoice.made()
        let mine = UserChoice.count, id = CGWindowID(window.id)
        let pid = owners[window.id] ?? windows.windows.first { $0.id == id }?.pid
        let arrival = await desktops.go(toSpace: window.place.space, on: window.place.display)
        var found = windows.windows.first { $0.id == id }
        if arrival == .arrived || arrival == .alreadyThere {
            // The app tells about its windows a moment after the desktop shows, and more slowly on the first visit.
            for _ in 0..<20 where found == nil && mine == UserChoice.count {
                try? await Task.sleep(for: .milliseconds(100))
                found = windows.windows.first { $0.id == id }
            }
        }
        guard mine == UserChoice.count else { return nil }
        switch arrival.next(windowFound: found != nil) {
        case .focus: if let found { windows.focus(found) }
        case .bringAppForward: if let pid { _ = await AXClient.shared.bringForward(pid) }
        case .explain(let reason): return reason
        case .nothing: break
        }
        return nil
    }
}
