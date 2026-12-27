import AppKit
import ApplicationServices
import UniBarCore

/// What the window that draws macOS's notifications shows now.
struct NoticeWindow: Sendable {
    var node: AXNode
    var frame: CGRect
    var notices: [CGRect] = []
    var ids: [String] = []
    /// It shows widgets or their button too. Then it is Notification Center itself.
    var hasOther = false
}

extension AXClient {
    /// nil while the window is not there. `id` is its window number.
    func noticeWindow(_ pid: pid_t, id: CGWindowID) -> NoticeWindow? {
        let windows = (copy(app(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []).map(AXNode.init)
        guard let node = windows.first(where: { PrivateCalls.windowID(of: $0.element) == id }), let frame = frame(node) else { return nil }
        var notices: [CGRect] = [], ids: [String] = [], hasOther = false, open = children(node), left = 150
        while let next = open.popLast(), left > 0 {
            left -= 1
            if text(next, kAXSubroleAttribute)?.hasPrefix("AXNotificationCenter") == true {
                if let place = self.frame(next), place.height > 10 {
                    notices.append(place)
                    ids.append(text(next, kAXIdentifierAttribute) ?? "")
                }
                continue
            }
            // The widgets, and the button to edit them. Buttons that come with the pointer on a notification do not count.
            if text(next, kAXIdentifierAttribute)?.hasPrefix("widget-") == true { hasOther = true; continue }
            open += children(next)
        }
        return NoticeWindow(node: node, frame: frame, notices: notices, ids: ids, hasOther: hasOther)
    }
}

/// Shows macOS's notifications right above UniBar, like the windows of the icons. The same for every app that sends one:
/// macOS draws all of them in one clear window, and UniBar moves that window down as soon as it comes.
@MainActor final class NoticeMover {
    static let shared = NoticeMover()
    private static let owner = "com.apple.notificationcenterui"

    private var isOn = false
    private var pid: pid_t?
    private var watch: AXWatch?
    private var launches: NSObjectProtocol?
    private var following: Task<Void, Never>?
    private var rest: Task<Void, Never>?
    private var hasNews = false
    /// The notifications that have shown already. They show again in Notification Center.
    private var known: Set<String> = []
    /// Set when UniBar itself opens Notification Center, so nothing has to be guessed.
    private var opensCenterUntil = Date.distantPast
    func willOpenCenter() { opensCenterUntil = .now.addingTimeInterval(1.5) }
    /// The window that UniBar has moved, and where macOS had it.
    private var moved: (node: AXNode, home: CGPoint)?
    /// Notification Center itself is open.
    private(set) var isCenterOpen = false
    /// What happened to the last notification, for the test report.
    private(set) var trace: [String] = []
    private var cameAt = Date.now
    private func mark(_ step: String) { if trace.count < 40 { trace.append("\(step) \(Int(-cameAt.timeIntervalSinceNow * 1000)) ms") } }

    /// Only while UniBar takes the place of the top bar. Otherwise the notifications are right where macOS has them.
    private var isWanted: Bool { isOn && AppState.shared.bars.machine.mode == .enhanced }

    func start() {
        guard !isOn, Permission.isGiven else { return }
        isOn = true
        // macOS starts this process again by itself, for example after an update of its widgets.
        let center = NSWorkspace.shared.notificationCenter
        launches = center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { if id == Self.owner { self?.connect() } }
        }
        connect()
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        if let launches { NSWorkspace.shared.notificationCenter.removeObserver(launches) }
        launches = nil
        watch?.stop()
        watch = nil
        rest?.cancel()
        moveBack()
    }

    /// At once and not in the background, because UniBar may be about to end.
    private func moveBack() {
        guard let last = moved else { return }
        var home = last.home
        moved = nil
        if let value = AXValueCreate(.cgPoint, &home) { AXUIElementSetAttributeValue(last.node.element, kAXPositionAttribute as CFString, value) }
    }

    private func connect() {
        watch?.stop()
        watch = nil
        pid = NSRunningApplication.runningApplications(withBundleIdentifier: Self.owner).first?.processIdentifier
        guard let pid else { return }
        let watch = AXWatch(pid: pid) { [weak self] _, _ in self?.look() }
        watch.listenToWindows(of: pid)
        watch.add([AXNode(element: AXUIElementCreateApplication(pid))], [kAXFocusedWindowChangedNotification, kAXLayoutChangedNotification, kAXCreatedNotification])
        self.watch = watch
        look()
    }

    /// Something has changed in the window of the notifications.
    private func look() {
        hasNews = true
        rest?.cancel()
        guard isWanted, following == nil else { return }
        following = Task {
            await follow()
            following = nil
            isCenterOpen = false
        }
    }

    /// Stays with the window until it is gone. Its own changes wake it up, so it can rest for a long time in between.
    private func follow() async {
        var missing = 0, quietSince = Date.now, display: CGRect?, showedAt = Date.now, widgetsAt: Date?
        defer { moveBack() }
        (trace, cameAt) = ([], .now)
        while isWanted, let pid {
            hasNews = false
            guard let seen = Self.window(of: pid) else {
                missing += 1
                (display, moved, widgetsAt) = (nil, nil, nil)           // macOS puts it back by itself before it shows it again
                if missing > 20 { return }
                await pause(10)
                continue
            }
            if missing > 0 || trace.isEmpty { mark("window \(seen.frame.minY)") }
            missing = 0
            if display == nil { (display, showedAt) = (Self.display(of: seen.frame), .now) }
            if let window = await AXClient.shared.noticeWindow(pid, id: seen.id), isWanted, let display, let room = Self.room(on: display) {
                // Who has asked for the real top bar can open Notification Center from it, and keeps the bar.
                let bars = AppState.shared.bars
                if window.hasOther || opensCenterUntil > .now { widgetsAt = .now }
                let isCenter = NoticeRule.isCenter(sinceWidgets: widgetsAt.map { -$0.timeIntervalSinceNow })
                let waits = !isCenter && NoticeRule.waits(for: window.ids, known: known, isPlaced: moved != nil, age: -showedAt.timeIntervalSinceNow)
                if isCenter, !isCenterOpen, !bars.isTopBarWanted {
                    TopBarHider.shared.hide(patience: 4) { NoticeMover.shared.isCenterOpen && !bars.isTopBarWanted }
                }
                isCenterOpen = isCenter
                if !waits { remember(window.ids) }
                if !waits, let place = NoticeRule.place(window: window.frame, notices: window.notices, hasOther: isCenter,
                                                home: room.home, ceiling: room.ceiling, floor: room.floor) {
                    moved = (window.node, room.home)
                    await AXClient.shared.move(window.node, to: place)
                    if !isWanted { return }
                    mark("moved to \(Int(place.y))")
                    quietSince = .now
                }
            }
            let quiet = -quietSince.timeIntervalSinceNow
            await pause(quiet < 0.6 ? 8 : quiet < 3 ? 60 : 1000)
        }
    }

    private func remember(_ ids: [String]) {
        if known.count > 500 { known = [] }
        known.formUnion(ids)
    }

    private func pause(_ milliseconds: Int) async {
        if hasNews { try? await Task.sleep(for: .milliseconds(4)); return }
        let rest = Task { _ = try? await Task.sleep(for: .milliseconds(milliseconds)) }
        self.rest = rest
        await rest.value
    }

    /// The clear window over a whole display. The widgets on the desktop belong to the same process, but lie below everything.
    static func window(of pid: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list where window[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer > 0, let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let box = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: box) else { continue }
            return (id, frame)
        }
        return nil
    }

    /// The display a window is on when it first shows. Displays can stand above each other, so both directions count.
    private static func display(of window: CGRect) -> CGRect? {
        let displays = NSScreen.screens.map { LivePicture.flipped($0.frame) }
        return displays.first { $0.contains(CGPoint(x: window.minX + 1, y: window.minY + 1)) } ?? displays.first
    }

    /// Where the window belongs without UniBar, and the two heights between which its notifications have room.
    private static func room(on display: CGRect) -> (home: CGPoint, ceiling: CGFloat, floor: CGFloat)? {
        let main = NSScreen.screens.first?.frame.maxY ?? 0
        guard let screen = NSScreen.screens.first(where: { LivePicture.flipped($0.frame) == display }), let id = PanelController.id(of: screen),
              let bar = ItemRegistry.shared.entries.first(where: { $0.key.hasPrefix("\(id)/") && $0.value.anchor.view?.window != nil })?.value.anchor else { return nil }
        return (display.origin, display.minY + 8, main - bar.barTop - 8)
    }
}
