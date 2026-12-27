import AppKit
import CoreServices
import Observation

/// The Trash: open it, drop files in, empty it, and eject disks. Finder does the work, so nothing is deleted by UniBar itself.
@MainActor @Observable final class TrashStore {
    /// Nil while macOS does not tell.
    private(set) var isFull: Bool?
    /// True for a moment while a disk is held over the Trash, so the icon can show the eject symbol.
    private(set) var isEjecting = false

    @ObservationIgnored private var frontWatch: NSObjectProtocol?
    @ObservationIgnored private var asking: Task<Void, Never>?
    @ObservationIgnored private var ejectMark: Task<Void, Never>?
    @ObservationIgnored private var askedAt = Date.distantPast
    @ObservationIgnored private var isRunning = false

    init() {}

    func start() {
        stop()
        isRunning = true
        // Files are mostly deleted in Finder, so leaving or entering an app is a good moment to look again.
        frontWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        askedAt = .distantPast
        refresh()
    }

    func stop() {
        isRunning = false
        if let frontWatch { NSWorkspace.shared.notificationCenter.removeObserver(frontWatch) }
        frontWatch = nil
        asking?.cancel()
        ejectMark?.cancel()
        isEjecting = false
    }

    /// Also call this when the pointer enters the icon. It never makes macOS ask for permission.
    func refresh() {
        guard askedAt.timeIntervalSinceNow < -3 else { return }
        count(mayAsk: false)
    }

    private func count(mayAsk: Bool) {
        guard isRunning else { return }
        askedAt = .now
        asking?.cancel()
        asking = Task { [weak self] in
            let number = await Task.detached(priority: .utility) { AppleEventCall.trashCount(mayAsk: mayAsk) }.value
            guard !Task.isCancelled, let self, let number else { return }
            if isFull != (number > 0) { isFull = number > 0 }
        }
    }

    /// Shows the Trash in Finder. The first time, macOS asks whether UniBar may talk to Finder.
    func open() {
        if !NSWorkspace.shared.open(URL.homeDirectory.appending(path: ".Trash")) {
            Task { _ = await Task.detached { AppleEventCall.openTrash() }.value }
        }
        count(mayAsk: true)
    }

    /// Files go to the Trash. Disks are ejected instead, as in the Dock.
    func recycle(_ urls: [URL]) {
        ejectMark?.cancel()
        isEjecting = false
        let disks = urls.filter(Self.isDisk), files = urls.filter { !Self.isDisk($0) }
        for disk in disks { eject(disk) }
        guard !files.isEmpty else { return }
        NSWorkspace.shared.recycle(files) { @Sendable [weak self] moved, error in
            let done = !moved.isEmpty, message = error?.localizedDescription
            Task { @MainActor [weak self] in
                if done { self?.isFull = true }
                guard let message else { return }
                MenuPresenter.tell("Some items were not moved to the Trash", message, button: "Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(files)
                }
            }
        }
    }

    func emptyAfterAsking() {
        MenuPresenter.confirm("Empty the Trash?", "Everything in the Trash is deleted forever. You cannot undo this.",
                              button: "Empty Trash", isDestructive: true) { [weak self] in
            Task { [weak self] in
                let trouble = await Task.detached { AppleEventCall.emptyTrash() }.value
                switch trouble {
                case nil: self?.count(mayAsk: false)
                case .denied: AppleEventCall.explainDenied("Finder", "empty the Trash")
                case .failed:
                    MenuPresenter.tell("Finder did not empty the Trash", "Some items may be in use. You can empty it in Finder.",
                                       button: "Open Trash") { [weak self] in self?.open() }
                }
            }
        }
    }

    // MARK: Disks

    nonisolated static func isDisk(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true && url.standardizedFileURL.path != "/"
    }

    /// Disks that can be ejected now.
    var disks: [URL] {
        let keys: [URLResourceKey] = [.volumeIsEjectableKey, .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]
        let all = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        return all.filter { url in
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsRootFileSystem != true else { return false }
            return values.volumeIsEjectable == true || values.volumeIsRemovable == true || values.volumeIsInternal != true
        }
    }

    /// Ejecting can take many seconds, so it does not run on the main thread.
    func eject(_ disk: URL) {
        Task {
            let message = await Task.detached { () -> String? in
                do { try NSWorkspace.shared.unmountAndEjectDevice(at: disk); return nil } catch { return error.localizedDescription }
            }.value
            guard let message else { return }
            MenuPresenter.tell("“\(AppStore.name(of: disk))” was not ejected", message, button: "Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([disk])
            }
        }
    }

    /// Call this when something is dragged over the icon. Shows the eject symbol when it is a disk.
    func draggedOver() {
        let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty, urls.allSatisfy(Self.isDisk) else { return }
        isEjecting = true
        ejectMark?.cancel()
        ejectMark = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.isEjecting = false }
        }
    }
}

/// Apple events to Finder and System Events. Each call waits for an answer, so it must not run on the main thread.
enum AppleEventCall {
    enum Trouble: Error, Equatable, Sendable { case denied, failed }
    private static let finder = "com.apple.finder"
    private static let systemEvents = "com.apple.systemevents"

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }

    /// "This item of that container" in the form macOS wants.
    private static func object(_ kind: String, form: String, _ data: NSAppleEventDescriptor,
                               of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor? {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: code("want"))
        record.setDescriptor(container, forKeyword: code("from"))
        record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
        record.setDescriptor(data, forKeyword: code("seld"))
        return record.coerce(toDescriptorType: code("obj "))
    }

    private static func property(_ name: String, of container: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor? {
        object("prop", form: "prop", NSAppleEventDescriptor(typeCode: code(name)), of: container)
    }

    private static func send(_ suite: String, _ event: String, to bundleID: String, _ parts: [String: NSAppleEventDescriptor?],
                             timeout: TimeInterval = 10) throws(Trouble) -> NSAppleEventDescriptor? {
        let message = NSAppleEventDescriptor(eventClass: code(suite), eventID: code(event),
                                             targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: bundleID),
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, part) in parts {
            guard let part else { throw Trouble.failed }
            message.setParam(part, forKeyword: code(key))
        }
        do {
            let reply = try message.sendEvent(options: [.waitForReply, .canInteract], timeout: timeout)
            if let problem = reply.paramDescriptor(forKeyword: code("errn"))?.int32Value, problem != 0 {
                throw problem == Int32(errAEEventNotPermitted) ? Trouble.denied : Trouble.failed
            }
            return reply.paramDescriptor(forKeyword: code("----"))
        } catch let trouble as Trouble {
            throw trouble
        } catch {
            throw (error as NSError).code == Int(errAEEventNotPermitted) ? Trouble.denied : Trouble.failed
        }
    }

    /// Whether macOS lets UniBar talk to this app, which must be running. Only with `mayAsk` can macOS show its question.
    private static func isAllowed(_ bundleID: String, mayAsk: Bool) -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        return withExtendedLifetime(target) {
            guard let address = target.aeDesc else { return false }
            return AEDeterminePermissionToAutomateTarget(address, AEEventClass(typeWildCard), AEEventID(typeWildCard), mayAsk) == noErr
        }
    }

    @MainActor static func explainDenied(_ name: String, _ job: String) {
        MenuPresenter.tell("macOS did not let UniBar use \(name)", "Turn on \(name) under UniBar in Automation, then \(job) again.",
                           button: "Open Settings…") { SettingsPage.automation.open() }
    }

    // MARK: Finder

    /// Nil when it is not known, for example without permission.
    static func trashCount(mayAsk: Bool) -> Int? {
        guard isAllowed(finder, mayAsk: mayAsk) else { return nil }
        let kind = NSAppleEventDescriptor(typeCode: code("cobj"))
        guard let answer = try? send("core", "cnte", to: finder, ["----": property("trsh"), "kocl": kind]) else { return nil }
        return Int(answer.int32Value)
    }

    static func openTrash() -> Trouble? {
        do {
            _ = try send("aevt", "odoc", to: finder, ["----": property("trsh")])
            _ = try send("misc", "actv", to: finder, [:])
            return nil
        } catch { return error }
    }

    static func emptyTrash() -> Trouble? {
        do {
            _ = try send("fndr", "empt", to: finder, ["----": property("trsh")], timeout: 600)
            return nil
        } catch { return error }
    }

    // MARK: Login items

    /// The files macOS opens at login. System Events must be running.
    private static func loginItems() throws(Trouble) -> [String] {
        var every = code("all ")
        let all = NSAppleEventDescriptor(descriptorType: code("abso"), data: Data(bytes: &every, count: 4)) ?? .null()
        guard let items = object("logi", form: "indx", all),
              let list = try send("core", "getd", to: systemEvents, ["----": property("ppth", of: items)]) else { return [] }
        guard list.numberOfItems > 0 else { return [] }
        return (1...list.numberOfItems).map { list.atIndex($0)?.stringValue ?? "" }
    }

    /// Nil when macOS has not allowed it yet or System Events is not running.
    static func opensAtLogin(_ path: String) -> Bool? {
        guard isAllowed(systemEvents, mayAsk: false) else { return nil }
        return (try? loginItems())?.contains(path)
    }

    /// The first time, macOS asks the user. System Events must be running.
    static func setOpensAtLogin(_ path: String, _ wanted: Bool) -> Trouble? {
        do {
            guard isAllowed(systemEvents, mayAsk: true) else { return .denied }
            let index = try loginItems().firstIndex(of: path)
            if wanted, index == nil {
                let details = NSAppleEventDescriptor.record()
                details.setDescriptor(NSAppleEventDescriptor(string: path), forKeyword: code("ppth"))
                details.setDescriptor(NSAppleEventDescriptor(boolean: false), forKeyword: code("hidn"))
                _ = try send("core", "crel", to: systemEvents,
                             ["kocl": NSAppleEventDescriptor(typeCode: code("logi")), "prdt": details])
            } else if !wanted, let index {
                let item = object("logi", form: "indx", NSAppleEventDescriptor(int32: Int32(index + 1)))
                _ = try send("core", "delo", to: systemEvents, ["----": item])
            }
            return nil
        } catch { return error }
    }

    /// System Events is a small helper of macOS without a window.
    @MainActor static func startSystemEvents() async -> Bool {
        if !NSRunningApplication.runningApplications(withBundleIdentifier: systemEvents).isEmpty { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: systemEvents) else { return false }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = false
        setup.addsToRecentItems = false
        return await withCheckedContinuation { waiting in
            NSWorkspace.shared.openApplication(at: url, configuration: setup) { @Sendable _, error in waiting.resume(returning: error == nil) }
        }
    }
}
