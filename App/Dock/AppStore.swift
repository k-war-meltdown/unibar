import AppKit
import ApplicationServices
import Observation
import UniBarCore
import UniformTypeIdentifiers

/// One app on the bar: pinned, running, or closed a short while ago.
struct AppEntry: Identifiable, Equatable, Sendable {
    var id: String          // the bundle ID, or the path of a program that has none
    var name: String
    var url: URL
    var pid: pid_t?
    var isPinned: Bool
    var isRecent: Bool
    /// Its disk is not connected. The app keeps its place and its icon.
    var isAway = false
}

/// Knows the apps the Dock would show, and opens them.
@MainActor @Observable final class AppStore {
    static let finder = "com.apple.finder"

    /// Regular apps in the order they were opened.
    private(set) var running: [NSRunningApplication] = []
    @ObservationIgnored var didLaunch: () -> Void = {}
    private(set) var frontID: String?
    /// What the bar shows. Kept, because names and places come from the disk and several parts ask for them all the time.
    private(set) var entries: [AppEntry] = []
    /// Apps that were clicked and are still starting.
    private(set) var launching: Set<String> = []
    /// The app that was just removed. `undoUnpin()` brings it back while this is set.
    private(set) var lastUnpinned: String?

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var listWatch: NSKeyValueObservation?
    /// Each watched app is kept too: macOS crashes when an app object goes away while it is still watched.
    @ObservationIgnored private var kindWatches: [pid_t: (app: NSRunningApplication, watch: NSKeyValueObservation)] = [:]
    @ObservationIgnored private var frontWatch: NSObjectProtocol?
    @ObservationIgnored private var frontKey: NSKeyValueObservation?
    @ObservationIgnored private var frontCheck: Task<Void, Never>?
    @ObservationIgnored private var following = 0
    @ObservationIgnored private var undoTask: Task<Void, Never>?
    @ObservationIgnored private var unpinnedAt = 0
    @ObservationIgnored private var places: [String: URL] = [:]
    @ObservationIgnored private var missing: Set<String> = []
    @ObservationIgnored private var icons: [String: NSImage] = [:]
    /// Pictures that stand in until the real icon can be read, and how often UniBar has tried.
    @ObservationIgnored private var standIns: [String: NSImage] = [:]
    @ObservationIgnored private let keeper = IconKeeper()
    @ObservationIgnored private var trying: Task<Void, Never>?
    @ObservationIgnored private var diskWatches: [NSObjectProtocol] = []
    @ObservationIgnored private var themeWatch: DistributedWatch?
    @ObservationIgnored private var savingIcons: Set<String> = []
    @ObservationIgnored private var saver: Task<Void, Never>?
    /// Goes up when an icon has changed, so everything that shows one is drawn again.
    private(set) var iconChanges = 0

    init(settings: SettingsStore) { self.settings = settings }

    func start() {
        stop()
        setUpOnce()
        // didLaunchApplicationNotification does not report every app, so watch the list itself.
        listWatch = NSWorkspace.shared.observe(\.runningApplications, options: [.initial]) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
        frontWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let named = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated { self?.frontChanged(named: named) }
            }
        frontKey = NSWorkspace.shared.observe(\.frontmostApplication) { [weak self] _, _ in Task { @MainActor in self?.frontChanged() } }
        watchDisks()
        frontChanged()
        followEntries()
        lookAgain()
    }

    /// Makes the list again whenever something it is made of changes.
    private func followEntries() {
        following += 1
        let mine = following
        let new = withObservationTracking { makeEntries() } onChange: { [weak self] in
            Task { @MainActor in if let self, self.following == mine { self.followEntries() } }
        }
        if new != entries { entries = new }
        rememberDisks()
    }

    func stop() {
        diskWatches.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        diskWatches = []
        themeWatch?.stop()
        themeWatch = nil
        saver?.cancel()
        saver = nil
        trying?.cancel()
        trying = nil
        listWatch = nil
        kindWatches.values.forEach { $0.watch.invalidate() }
        kindWatches = [:]
        if let frontWatch { NSWorkspace.shared.notificationCenter.removeObserver(frontWatch) }
        frontWatch = nil
        frontKey = nil
        frontCheck?.cancel()
        following += 1
        undoTask?.cancel()
        lastUnpinned = nil
    }

    // MARK: The list

    static func id(_ app: NSRunningApplication) -> String {
        app.bundleIdentifier ?? (app.bundleURL ?? app.executableURL)?.path ?? "pid-\(app.processIdentifier)"
    }

    /// Pinned apps, then the other running apps, then up to three recent ones.
    private func makeEntries() -> [AppEntry] {
        var live: [String: NSRunningApplication] = [:]
        for app in running where live[Self.id(app)] == nil { live[Self.id(app)] = app }
        let pins = pinned
        var shown = Set(pins)
        var list = pins.compactMap { entry($0, live[$0], isPinned: true) }
        for app in running {
            let id = Self.id(app)
            if shown.insert(id).inserted, let new = entry(id, app) { list.append(new) }
        }
        if settings.value.recentApps != .hide {
            let recent = settings.value.recents.filter { !shown.contains($0) }.compactMap { entry($0, nil, isRecent: true) }
            list += recent.prefix(3)
        }
        return list
    }

    private func entry(_ id: String, _ app: NSRunningApplication?, isPinned: Bool = false, isRecent: Bool = false) -> AppEntry? {
        let there = app?.bundleURL ?? app?.executableURL ?? place(of: id), known = settings.value.externalApps[id]
        guard DiskRule.shows(isPinned: isPinned, isThere: there != nil, known: known), let url = there ?? known.map({ URL(filePath: $0) }) else { return nil }
        return AppEntry(id: id, name: app?.localizedName ?? Self.name(of: url), url: url, pid: app?.processIdentifier,
                        isPinned: isPinned, isRecent: isRecent, isAway: there == nil)
    }

    nonisolated static func name(of url: URL) -> String {
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    private func place(of id: String) -> URL? {
        if let known = places[id] { return known }
        if missing.contains(id) { return nil }
        let url = id.hasPrefix("/") ? URL(filePath: id) : NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
        guard let url, FileManager.default.fileExists(atPath: url.path), !url.path.contains("/.Trash/") else {
            missing.insert(id)
            return nil
        }
        places[id] = url
        return url
    }

    // MARK: Icons and disks

    /// One icon at a time while nothing else is going on, and at the end the files nobody needs any more go.
    private func saveIconsLater() {
        guard !savingIcons.isEmpty, saver == nil else { return }
        saver = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            while let self, !Task.isCancelled, let id = savingIcons.popFirst() {
                if let entry = entries.first(where: { $0.id == id }) { _ = icon(entry) }
                try? await Task.sleep(for: .milliseconds(60))
            }
            guard let self, !Task.isCancelled else { return }
            keeper.keep(only: settings.value.externalApps.keys + entries.map(\.id))
            saver = nil
        }
    }

    /// The real icon, or the best there is until it can be read. Only a real one is kept.
    func icon(_ entry: AppEntry) -> NSImage {
        _ = iconChanges
        let path = entry.url.path
        if let known = icons[path] ?? standIns[path] { return known }
        let found = readIcon(entry)
        if found.isReal { icons[path] = found.image } else {
            standIns[path] = found.image
            lookAgain()
        }
        return found.image
    }

    /// For previews, the switcher and the menu bar icons: the same icon as in the row of apps.
    func icon(of app: NSRunningApplication) -> NSImage {
        guard let url = app.bundleURL ?? app.executableURL else { return app.icon ?? NSWorkspace.shared.icon(for: .applicationBundle) }
        return icon(AppEntry(id: Self.id(app), name: app.localizedName ?? "", url: url, pid: app.processIdentifier, isPinned: false, isRecent: false))
    }

    /// The first real icon there is. macOS gives a blank document for an app whose disk is away, and also for one that was moved,
    /// updated or deleted while it is open.
    private func readIcon(_ entry: AppEntry) -> (image: NSImage, isReal: Bool) {
        let running = entry.pid.flatMap { NSRunningApplication(processIdentifier: $0)?.icon }
        // Without its link, an app does not get the small arrow of an alias.
        let real = entry.url.resolvingSymlinksInPath().path
        guard entry.url.pathExtension == "app" else { return (running ?? NSWorkspace.shared.icon(forFile: real), true) }
        let image = NSWorkspace.shared.icon(forFile: real), isExternal = DiskRule.isExternal(real), isThere = FileManager.default.fileExists(atPath: real)
        if DiskRule.mayKeep(isStandIn: keeper.isStandIn(image), isThere: isThere) {
            return (isExternal ? keeper.freeze(image, as: entry.id) : image, true)
        }
        if let running, !keeper.isStandIn(running) { return (keeper.freeze(running, as: entry.id), true) }
        if let saved = keeper.saved(entry.id) { return (saved, false) }
        // Another copy of the same app looks the same.
        if let copy = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: entry.id)
            .first(where: { $0.path != entry.url.path && FileManager.default.fileExists(atPath: $0.path) }) {
            let other = NSWorkspace.shared.icon(forFile: copy.resolvingSymlinksInPath().path)
            if !keeper.isStandIn(other) { return (other, false) }
        }
        // An app that has no icon of its own looks like an app, never like a document.
        return (NSWorkspace.shared.icon(for: .applicationBundle), isThere && !isExternal)
    }

    /// Looks a few times more for what is missing. After that, only a disk that comes or an app that opens starts it again.
    private func lookAgain() {
        guard trying == nil else { return }
        trying = Task { [weak self] in
            for wait in DiskRule.waits {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled, let self else { return }
                if missing.isEmpty, standIns.isEmpty { break }
                forgetMissing()
            }
            self?.trying = nil
        }
    }

    /// Apps without a place and pictures that only stand in are read again. Everything real stays.
    private func forgetMissing() {
        let hadStandIns = !standIns.isEmpty
        missing = []
        standIns = [:]
        followEntries()
        for entry in entries where icons[entry.url.path] == nil { _ = icon(entry) }
        if hadStandIns { iconChanges += 1 }
    }

    /// A disk came or went. The icons stay, because an app on a disk that is away still shows.
    private func watchDisks() {
        let center = NSWorkspace.shared.notificationCenter
        // macOS can have other icons for dark and light.
        themeWatch = DistributedWatch("AppleInterfaceThemeChangedNotification") { [weak self] _ in
            guard let self else { return }
            (icons, standIns) = ([:], [:])
            iconChanges += 1
        }
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            diskWatches.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let disk = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path
                MainActor.assumeIsolated { self?.diskChanged(disk ?? "/Volumes") }
            })
        }
    }
    private func diskChanged(_ disk: String) {
        places = places.filter { !DiskRule.isOn($0.value.path, disk: disk) }
        FolderFaces.forget()                    // a folder of the bar can be a link to that disk
        iconChanges += 1
        trying?.cancel()
        trying = nil
        forgetMissing()
        lookAgain()
    }

    /// Notes where the pinned apps on other disks are, for the time when their disk is away.
    private func rememberDisks() {
        var known = settings.value.externalApps.filter { pinned.contains($0.key) }
        for entry in entries where entry.isPinned && !entry.isAway {
            let isExternal = DiskRule.isExternal(entry.url.resolvingSymlinksInPath().path)
            known[entry.id] = isExternal ? entry.url.path : nil
        }
        // Also the ones behind the More Apps button, so that every icon is saved before its disk goes.
        for entry in entries where known[entry.id] != nil && icons[entry.url.path] == nil { savingIcons.insert(entry.id) }
        saveIconsLater()
        if known != settings.value.externalApps { settings.value.externalApps = known }
    }

    private func refresh() {
        guard listWatch != nil else { return }
        let all = NSWorkspace.shared.runningApplications.filter { $0 != .current }
        watchKinds(all)
        let regular = all.filter { $0.activationPolicy == .regular }
        let kept = running.filter { regular.contains($0) }
        let new = regular.filter { !kept.contains($0) }
            .sorted { ($0.launchDate ?? .distantFuture) < ($1.launchDate ?? .distantFuture) }
        let closed = running.filter { !all.contains($0) }
        missing = []
        for app in closed {
            guard let url = app.bundleURL else { continue }
            icons[url.path] = nil       // an app that was updated may have a new icon or a new place
            places[Self.id(app)] = nil
        }
        remember(closed)
        if kept + new != running { running = kept + new }
        if !new.isEmpty { didLaunch() }
        let started = launching.intersection(running.map { Self.id($0) })
        if !started.isEmpty { launching.subtract(started) }
        frontChanged()
    }

    /// Some apps turn from a menu bar app into a regular one, or back, while they run.
    private func watchKinds(_ apps: [NSRunningApplication]) {
        let pids = Set(apps.map(\.processIdentifier))
        for (pid, entry) in kindWatches where !pids.contains(pid) {
            entry.watch.invalidate()
            kindWatches[pid] = nil
        }
        for app in apps where kindWatches[app.processIdentifier] == nil {
            let watch = app.observe(\.activationPolicy) { [weak self] _, _ in
                Task { @MainActor in self?.refresh() }
            }
            kindWatches[app.processIdentifier] = (app, watch)
        }
    }

    private func remember(_ closed: [NSRunningApplication]) {
        let pins = pinned
        let ids = closed.filter { $0.bundleURL != nil }.map { Self.id($0) }.filter { !pins.contains($0) }
        guard !ids.isEmpty else { return }
        var recents = settings.value.recents
        for id in ids {
            recents.removeAll { $0 == id }
            recents.insert(id, at: 0)
        }
        settings.value.recents = Array(recents.prefix(10))
    }

    /// UniBar's own windows do not count: the user's app stays marked as the front one.
    /// macOS's notice names the new app. Asking macOS right then can still give the app before it, so that comes second,
    /// and a moment later UniBar checks once more.
    private func frontChanged(named: pid_t? = nil) {
        settle(named: named)
        frontCheck?.cancel()
        frontCheck = Task { [weak self] in
            for wait in [120, 500] {
                try? await Task.sleep(for: .milliseconds(wait))
                if Task.isCancelled { return }
                self?.settle(named: nil)
            }
        }
    }

    private func settle(named: pid_t?) {
        let reported = NSWorkspace.shared.frontmostApplication.map { Self.id($0) }
        let name = named.flatMap { NSRunningApplication(processIdentifier: $0) }.map { Self.id($0) }
        let id = FrontApp.pick(named: name, reported: reported, own: Self.id(.current), last: frontID)
        if id != frontID { frontID = id }
    }

    // MARK: Opening

    func open(_ entry: AppEntry) {
        UserChoice.made()
        if entry.isAway {
            MenuPresenter.tell("“\(entry.name)” is on a disk that is not connected", "Connect the disk, and the app opens again.", button: "Remove from UniBar") {
                [weak self] in self?.unpin(entry.id)
            }
            return
        }
        settings.value.launchCounts[entry.id, default: 0] += 1
        if entry.pid == nil, launching.insert(entry.id).inserted {
            Task {                                  // an app that never starts must not hop forever
                try? await Task.sleep(for: .seconds(8))
                if launching.contains(entry.id) { launching.remove(entry.id) }
            }
        }
        launch(entry.url)
    }

    /// Brings a running app to the front. When all its windows are minimized, the last one comes back.
    func activate(_ entry: AppEntry) {
        guard let pid = entry.pid, let app = NSRunningApplication(processIdentifier: pid) else { open(entry); return }
        UserChoice.made()
        frontID = entry.id                          // the mark follows the click at once
        if app.isHidden { app.unhide() }
        let url = entry.url
        Task {
            guard await AXClient.shared.bringForward(pid) else { launch(url); return }
            let windows = await AXClient.shared.windows(pid)
            if let last = windows.first, windows.allSatisfy(\.isMinimized) {
                await AXClient.shared.setFlag(last.node, kAXMinimizedAttribute, false)
            }
        }
    }

    /// Files that were dropped on an app.
    func open(_ urls: [URL], with entry: AppEntry) {
        guard !urls.isEmpty else { return }
        UserChoice.made()
        if entry.id == Self.finder { NSWorkspace.shared.activateFileViewerSelecting(urls); return }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        NSWorkspace.shared.open(urls, withApplicationAt: entry.url, configuration: setup) { @Sendable _, error in
            if let error { NSLog("UniBar: files could not be opened: %@", error.localizedDescription) }
        }
    }

    /// macOS itself tells the user when an app cannot be opened.
    private func launch(_ url: URL) {
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: setup) { @Sendable _, error in
            if let error { NSLog("UniBar: an app could not be opened: %@", error.localizedDescription) }
        }
    }

    // MARK: Pinned apps

    /// Bundle IDs. Finder is always first.
    var pinned: [String] {
        get { [Self.finder] + settings.value.pinned.filter { $0 != Self.finder } }
        set {
            settings.value.pinned = [Self.finder] + newValue.filter { $0 != Self.finder }
            followEntries()                         // now, so a dragged icon does not jump back for a moment
        }
    }

    func movePinned(_ id: String, by steps: Int) {
        var ids = pinned
        guard steps != 0, id != Self.finder, let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: min(max(from + steps, 1), ids.count))
        pinned = ids
    }

    func pin(_ id: String) {
        guard !pinned.contains(id) else { return }
        pinned.append(id)
        settings.value.recents.removeAll { $0 == id }
        if lastUnpinned == id { forgetUndo() }
    }

    /// For an app dropped on the bar. Returns false when the file is not an app.
    @discardableResult func pin(appAt url: URL) -> Bool {
        guard url.pathExtension == "app", let id = Bundle(url: url)?.bundleIdentifier else { return false }
        places[id] = url
        pin(id)
        return true
    }

    func unpin(_ id: String) {
        guard id != Self.finder, let index = pinned.firstIndex(of: id) else { return }
        pinned.remove(at: index)
        unpinnedAt = index
        lastUnpinned = id
        undoTask?.cancel()
        undoTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { self?.lastUnpinned = nil }
        }
    }

    func undoUnpin() {
        guard let id = lastUnpinned else { return }
        var ids = pinned
        if !ids.contains(id) { ids.insert(id, at: min(max(unpinnedAt, 1), ids.count)) }
        pinned = ids
        forgetUndo()
    }

    private func forgetUndo() {
        undoTask?.cancel()
        lastUnpinned = nil
    }

    // MARK: Folders

    /// For a folder dropped on the right end of the bar. Returns false when it is not a folder.
    @discardableResult func addFolder(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard values?.isDirectory == true, values?.isPackage != true else { return false }
        if !settings.value.folders.contains(url.path) { settings.value.folders.append(url.path) }
        return true
    }

    func removeFolder(_ path: String) { settings.value.folders.removeAll { $0 == path } }

    // MARK: First start

    private func setUpOnce() {
        if !settings.value.dockImported, let ids = Self.dockApps() {
            pinned = settings.value.pinned + ids.filter { !settings.value.pinned.contains($0) }
            settings.value.dockImported = true
        }
        if settings.value.pinned.first != Self.finder { pinned = settings.value.pinned }
        if !settings.value.foldersSetUp {
            let downloads = URL.downloadsDirectory.path
            if !settings.value.folders.contains(downloads) { settings.value.folders.append(downloads) }
            settings.value.foldersSetUp = true
        }
    }
}

extension AppStore {
    /// The apps the user keeps in the Dock. This only reads the Dock's list. Nil when macOS does not give it.
    private static func dockApps() -> [String]? {
        guard let tiles = CFPreferencesCopyAppValue("persistent-apps" as CFString, DockProfile.domain as CFString) as? [[String: Any]]
        else { return nil }
        var ids: [String] = []
        for tile in tiles {
            guard let data = tile["tile-data"] as? [String: Any] else { continue }
            let text = (data["file-data"] as? [String: Any])?["_CFURLString"] as? String ?? ""
            let url = text.hasPrefix("file:") ? URL(string: text) : text.isEmpty ? nil : URL(filePath: text)
            let exists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            let own = exists ? url.flatMap { Bundle(url: $0)?.bundleIdentifier } : nil
            guard let id = data["bundle-identifier"] as? String ?? own, !ids.contains(id), id != Bundle.main.bundleIdentifier else { continue }
            if exists || NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) != nil { ids.append(id) }
        }
        return ids
    }
}
