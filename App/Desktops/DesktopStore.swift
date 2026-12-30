import AppKit
import ApplicationServices
import Observation
import UniBarCore

/// An app that a desktop shows in the bar.
struct DesktopApp: Identifiable, Equatable {
    let id: String
    let pid: pid_t
    let name: String
}

extension WindowStore {
    var desktopMembershipRows: [Int: DesktopMemberships.Window] {
        Dictionary(rows.map { (Int($0.id), DesktopMemberships.Window(pid: $0.pid, display: $0.display)) }) { first, _ in first }
    }
}

/// The desktops of one display, in Mission Control order. Full-screen apps are desktops of their own.
struct DisplayDesktops: Equatable {
    struct Space: Equatable { let id: Int; let isFullScreen: Bool }
    let display: CGDirectDisplayID
    /// macOS calls the entry "Main" when all displays share their desktops.
    let isShared: Bool
    let spaces: [Space]
    let currentID: Int
    var desktops: [Space] { spaces.filter { !$0.isFullScreen } }

    init?(_ raw: [String: Any]) {
        guard let name = raw["Display Identifier"] as? String, let list = raw["Spaces"] as? [[String: Any]] else { return nil }
        isShared = name == "Main"
        if isShared { display = CGMainDisplayID() } else {
            guard let uuid = CFUUIDCreateFromString(nil, name as CFString) else { return nil }
            display = CGDisplayGetDisplayIDFromUUID(uuid)
        }
        spaces = list.compactMap { space in
            (space["ManagedSpaceID"] as? Int).map { Space(id: $0, isFullScreen: space["type"] as? Int == 4) }
        }
        currentID = (raw["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int ?? 0
    }
}

/// Knows the desktops and switches between them with the user's own Mission Control shortcuts.
@MainActor @Observable final class DesktopStore {
    private(set) var displays: [DisplayDesktops] = []
    /// Set when desktops cannot be switched, with what the user can do about it.
    private(set) var problem: String?
    /// Counts the switches that did not work.
    private(set) var failures = 0
    /// The desktop the user has just chosen. The bar marks it at once, while macOS is still switching.
    private var expected: (display: CGDirectDisplayID, id: Int)?
    /// For the test report.
    @ObservationIgnored private(set) var report = "never used"
    /// Tells the window list which desktop comes, so the bar can show its windows at once.
    @ObservationIgnored var willShow: (Set<Int>) -> Void = { _ in }
    @ObservationIgnored var switchFailed: () -> Void = {}
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var move: Task<Void, Never>?
    /// Whoever waits for the end of a switch. Every way out answers.
    @ObservationIgnored private var answer: ((DesktopArrival) -> Void)?
    @ObservationIgnored private var scrolled = DesktopScroll()

    private static let missionControlApp = URL(filePath: "/System/Applications/Mission Control.app")
    private static let shortcutsOff =
        "To switch desktops, turn on “Move left a space” and “Move right a space” under Keyboard Shortcuts, Mission Control."

    init(settings: SettingsStore) { self.settings = settings }

    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.activeSpaceDidChangeNotification),
            (workspace, NSWorkspace.didActivateApplicationNotification),      // macOS sends nothing when a desktop is added
            (.default, NSApplication.didChangeScreenParametersNotification),
        ]
        for (center, name) in names {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }))
        }
        reload()
        checkShortcuts()
    }

    func stop() {
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
        move?.cancel()
        move = nil
        expected = nil
        reply(.cancelled)
    }

    func reload() {
        // Mission Control may return an incomplete snapshot during a transition.
        guard let raw = PrivateCalls.displayDesktops(), !raw.isEmpty else { return }
        let new = raw.compactMap(DisplayDesktops.init)
        guard new.count == raw.count, new.allSatisfy({ entry in entry.spaces.contains { $0.id == entry.currentID } }) else { return }
        if new != displays { displays = new }
    }

    func checkShortcuts() {
        let keys = Self.shortcuts()
        let new = Self.key(79, in: keys) == nil || Self.key(81, in: keys) == nil ? Self.shortcutsOff : nil
        if new != problem { problem = new }
    }

    private func entry(_ display: CGDirectDisplayID) -> DisplayDesktops? {
        displays.first { $0.display == display } ?? displays.first { $0.isShared } ?? (displays.count == 1 ? displays.first : nil)
    }

    func count(on display: CGDirectDisplayID) -> Int { max(1, entry(display)?.desktops.count ?? 1) }

    /// macOS's own number for a desktop. It is good until the next restart.
    func space(_ index: Int, on display: CGDirectDisplayID) -> Int? {
        entry(display).flatMap { $0.desktops.indices.contains(index) ? $0.desktops[index].id : nil }
    }

    /// Counted from 0. Nil while a full-screen app is in front.
    func current(on display: CGDirectDisplayID) -> Int? {
        guard let entry = self.entry(display) else { return 0 }
        let id = expected.flatMap { $0.display == display ? $0.id : nil } ?? entry.currentID
        return entry.desktops.firstIndex { $0.id == id }
    }

    // MARK: Switching

    func go(to index: Int, on display: CGDirectDisplayID) {
        if move == nil { reload() }
        guard let entry = self.entry(display), entry.desktops.indices.contains(index) else { return }
        UserChoice.made()
        start(entry.desktops[index], in: entry, on: display)
    }

    /// Goes to a desktop or a full-screen app and waits until it shows. What went wrong is in the answer, not in `problem`.
    func go(toSpace id: Int, on display: CGDirectDisplayID) async -> DesktopArrival {
        if move == nil { reload() }
        guard let entry = self.entry(display), let target = entry.spaces.first(where: { $0.id == id }) else {
            return .failed("This desktop is no longer there.")
        }
        return await withCheckedContinuation { waiting in start(target, in: entry, on: display) { waiting.resume(returning: $0) } }
    }

    private func reply(_ arrival: DesktopArrival) {
        let answer = answer
        self.answer = nil
        answer?(arrival)
    }

    /// -1 is one to the left and 1 is one to the right.
    func step(_ direction: Int, on display: CGDirectDisplayID) {
        guard direction != 0 else { return }
        if move == nil { reload() }
        guard let entry = self.entry(display), let now = place(in: entry, display) else { return }
        UserChoice.made()
        let next = now + direction.signum()
        if entry.spaces.indices.contains(next) { start(entry.spaces[next], in: entry, on: display) }
    }

    /// Where the display is, or is on its way to.
    private func place(in entry: DisplayDesktops, _ display: CGDirectDisplayID) -> Int? {
        let id = expected.flatMap { $0.display == display ? $0.id : nil } ?? entry.currentID
        return entry.spaces.firstIndex { $0.id == id }
    }

    /// The bar changes at once. macOS reports a switch only when its slide or fade is over, which takes a second with "Reduce motion".
    private func start(_ target: DisplayDesktops.Space, in entry: DisplayDesktops, on display: CGDirectDisplayID,
                       answer new: ((DesktopArrival) -> Void)? = nil) {
        func refuse(_ reason: String) { if let new { new(.failed(reason)) } else { problem = reason; failures += 1 } }
        guard let from = place(in: entry, display), let to = entry.spaces.firstIndex(of: target) else {
            new?(.failed("macOS does not tell which desktop shows."))
            return
        }
        guard from != to else {
            // On its way there already: the newest one waits for the same end.
            if move != nil, let new { reply(.cancelled); answer = new } else { new?(.alreadyThere) }
            return
        }
        guard Permission.isGiven else { refuse("UniBar needs System & App Protection Override to switch desktops."); return }
        guard let keys = keys(from: from, to: to, in: entry) else { refuse(Self.shortcutsOff); return }
        move?.cancel()                              // now, or its end could be taken for the end of this one
        reply(.cancelled)
        answer = new
        expected = (display, target.id)
        willShow(Set(displays.filter { $0 != entry }.map(\.currentID)).union([target.id]))
        let began = Date.now
        move = Task { [weak self] in
            guard let self else { return }
            var keys = keys, lastSeen = entry.currentID
            for _ in 0..<3 {
                for key in keys {
                    KeyPoster.shortcut(keyCode: key.code, flags: key.flags)
                    if keys.count > 1 { try? await Task.sleep(for: .milliseconds(60)) }
                    if Task.isCancelled { return }
                }
                guard let now = await changed(from: lastSeen, on: display) else { break }
                if Task.isCancelled { return }
                if now == target.id { finish(nil, "macOS told after \(Int(-began.timeIntervalSinceNow * 1000)) ms"); return }
                // macOS left some steps out, for example during its fade. Do the rest from where it stopped.
                lastSeen = now
                guard let entry = self.entry(display), let here = entry.spaces.firstIndex(where: { $0.id == now }),
                      let there = entry.spaces.firstIndex(of: target), let rest = self.keys(from: here, to: there, in: entry) else { break }
                keys = rest
            }
            if !Task.isCancelled { finish("macOS did not switch the desktop. Check the Mission Control keyboard shortcuts.", "did not switch") }
        }
    }

    private func finish(_ trouble: String?, _ note: String) {
        move = nil
        expected = nil
        report = note
        // A switch that somebody waits for tells its trouble there. The bar's own popover would close the launcher.
        if problem != trouble, trouble == nil || answer == nil { problem = trouble }
        if trouble != nil, answer == nil { failures += 1 }
        reload()
        if trouble != nil { switchFailed() }
        reply(trouble.map(DesktopArrival.failed) ?? .arrived)
    }

    /// The user's own Mission Control shortcuts: the one for this desktop, or one step after the other. Nil when they are off.
    private func keys(from: Int, to: Int, in entry: DisplayDesktops) -> [Key]? {
        let keys = Self.shortcuts()
        if let index = entry.desktops.firstIndex(of: entry.spaces[to]) {
            // Mission Control numbers the desktops across all displays.
            let earlier = displays.prefix(while: { $0 != entry }).reduce(0) { $0 + $1.desktops.count }
            if earlier + index < 9, let direct = Self.key(118 + earlier + index, in: keys) { return [direct] }
        }
        switch DesktopMove.between(from, and: to) {
        case .left(let steps): return Self.key(79, in: keys).map { Array(repeating: $0, count: steps) }
        case .right(let steps): return Self.key(81, in: keys).map { Array(repeating: $0, count: steps) }
        case nil: return []
        }
    }

    func scroll(_ delta: CGFloat, on display: CGDirectDisplayID) {
        let event = NSApp.currentEvent.flatMap { $0.type == .scrollWheel ? $0 : nil }
        if let event, !event.momentumPhase.isEmpty { return }        // the trackpad rolling on after the fingers left
        guard let direction = scrolled.add(delta, isPrecise: event?.hasPreciseScrollingDeltas == true, began: event?.phase.contains(.began) == true,
                                           hasPhase: event?.phase.isEmpty == false, at: ProcessInfo.processInfo.systemUptime) else { return }
        step(settings.value.reverseScroll ? -direction : direction, on: display)
    }

    /// Waits until macOS reports another desktop, and says which one.
    private func changed(from before: Int, on display: CGDirectDisplayID) async -> Int? {
        for _ in 0..<150 {
            try? await Task.sleep(for: .milliseconds(20))
            if Task.isCancelled { return nil }
            reload()
            if let now = entry(display)?.currentID, now != before { return now }
        }
        return nil
    }

    // MARK: The user's own shortcuts

    private struct Key { let code: CGKeyCode; let flags: CGEventFlags }

    private static func shortcuts() -> [String: Any] {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any] ?? [:]
    }

    /// The keys of one macOS shortcut, or nil when it is off. A missing entry means that the user never changed it.
    private static func key(_ id: Int, in all: [String: Any]) -> Key? {
        let digits: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]       // the keys 1 to 9
        let standard: Key? = switch id {
        case 79: Key(code: 123, flags: [.maskControl, .maskSecondaryFn])
        case 81: Key(code: 124, flags: [.maskControl, .maskSecondaryFn])
        case 36: Key(code: 103, flags: .maskSecondaryFn)                       // F11
        case 118...126: Key(code: digits[id - 118], flags: .maskControl)
        default: nil
        }
        guard let entry = all[String(id)] as? [String: Any] else { return id < 118 ? standard : nil }     // Desktop 1 to 9 are off at first
        guard (entry["enabled"] as? NSNumber)?.boolValue == true else { return nil }
        guard let value = entry["value"] as? [String: Any], let numbers = value["parameters"] as? [Int], numbers.count == 3 else { return standard }
        guard let code = CGKeyCode(exactly: numbers[1]), code != 0xFFFF, let flags = UInt64(exactly: numbers[2]) else { return nil }
        return Key(code: code, flags: CGEventFlags(rawValue: flags))
    }

    // MARK: Showing everything

    /// Mission Control's own app moves all windows aside when it is opened with "1".
    func showDesktop() { openMissionControl(["1"], otherwise: 36) }

    func missionControl() { openMissionControl([], otherwise: nil) }

    private func openMissionControl(_ arguments: [String], otherwise shortcut: Int?) {
        PopoverCenter.shared.close()
        let setup = NSWorkspace.OpenConfiguration()
        setup.arguments = arguments
        setup.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: Self.missionControlApp, configuration: setup) { @Sendable _, error in
            let failed = error != nil
            Task { @MainActor in
                guard failed, let shortcut, let key = Self.key(shortcut, in: Self.shortcuts()) else { return }
                KeyPoster.shortcut(keyCode: key.code, flags: key.flags)
            }
        }
    }

    #if DEBUG
    /// Shows an example, for drawings.
    func pretend(_ example: [DisplayDesktops]) { displays = example }
    #endif
}

extension DesktopStore {
    var windowPlaces: [Int: WindowPlace] {
        var places: [Int: WindowPlace] = [:]
        for entry in displays {
            for space in entry.spaces {
                places[space.id] = WindowPlace(space: space.id, display: entry.display, desktop: entry.desktops.firstIndex(of: space).map { $0 + 1 })
            }
        }
        return places
    }

    @concurrent nonisolated static func elsewhere(names: [pid_t: (id: String, name: String)], places: [Int: WindowPlace],
                                                  showing: Set<Int>) async -> (windows: [(window: OtherWindow, pid: pid_t)], spaces: [Int: [Int]]) {
        var memberships: [Int: [Int]] = [:]
        let all = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let windows: [(window: OtherWindow, pid: pid_t)] = all.compactMap { raw in
            guard raw[kCGWindowLayer as String] as? Int == 0, (raw[kCGWindowAlpha as String] as? Double ?? 0) > 0,
                  let pid = raw[kCGWindowOwnerPID as String] as? pid_t, let app = names[pid],
                  let id = raw[kCGWindowNumber as String] as? CGWindowID, let bounds = raw[kCGWindowBounds as String] as? [String: Any],
                  (bounds["Width"] as? Double ?? 0) >= 80, (bounds["Height"] as? Double ?? 0) >= 60 else { return nil }
            let spaces = PrivateCalls.desktops(showing: id), isOnScreen = raw[kCGWindowIsOnscreen as String] as? Bool ?? false
            memberships[Int(id)] = spaces
            guard OtherWindows.isElsewhere(spaces: spaces, showing: showing, isOnScreen: isOnScreen, isAppHidden: false),
                  let place = spaces.compactMap({ places[$0] }).first else { return nil }
            var window = OtherWindow(id: Int(id), title: raw[kCGWindowName as String] as? String ?? "", app: app.name, place: place, file: nil)
            window.appID = app.id
            return (window, pid)
        }
        return (windows, memberships)
    }
}

extension DesktopStore {
    @concurrent nonisolated static func memberships(of ids: [Int]) async -> [Int: [Int]] {
        var result: [Int: [Int]] = [:]
        for id in ids {
            if Task.isCancelled { break }
            result[id] = PrivateCalls.desktops(showing: CGWindowID(id))
        }
        let empty = result.compactMap { $0.value.isEmpty ? $0.key : nil }
        if !empty.isEmpty, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
            for id in empty {
                if Task.isCancelled { break }
                result[id] = PrivateCalls.desktops(showing: CGWindowID(id))
            }
        }
        return result
    }
}
