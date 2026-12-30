import AppKit
import ApplicationServices
import Observation
import UniBarCore

/// Opens any app's icon and shows whatever opens right above UniBar. There is no code for single apps:
/// UniBar covers the spot at the top, clicks the icon, moves the window down and takes the cover away.
@MainActor @Observable final class TrayOpener {
    enum Click: String { case normal, right, option }

    /// The icon whose window is open now.
    private(set) var openID: String? { didSet { if openID != nil { isOpening = false } } }
    /// An icon was clicked, and its app has not shown anything yet. It ends by itself, because some apps show nothing.
    private(set) var isOpening = false
    @ObservationIgnored private var expecting: Task<Void, Never>?
    /// Called once when a right click has opened nothing.
    @ObservationIgnored var nothingOpened: ((String) -> Void)?
    /// The icon whose window was seen last, and when.
    @ObservationIgnored private var seen: (id: String, at: Date)?
    /// Only the newest watcher of an app works. Older ones end by themselves.
    @ObservationIgnored private var watcher: [pid_t: UUID] = [:]
    /// The part of a pill's panel that can be seen, in screen coordinates.
    @ObservationIgnored private var shownPart = NSRect.zero
    /// Windows that UniBar has moved down or copied. They do not hang from the top any more, but still belong to their icon.
    @ObservationIgnored private var placed: Set<CGWindowID> = []
    @ObservationIgnored var isOn = false {
        didSet {
            if isOn { CoverCamera.shared.warmUp(); return }
            clickedAt = .distantPast
            expecting?.cancel()
            isOpening = false
            openID = nil
            watcher.removeAll()
            rests.values.forEach { $0.cancel() }
            rests.removeAll()
            changed.removeAll()
            placed.removeAll()
            stopWatchingOutside()
        }
    }
    /// The short rests between two looks at an app. A change of its windows ends them at once.
    @ObservationIgnored private var rests: [pid_t: Task<Void, Never>] = [:]
    @ObservationIgnored private var changed: Set<pid_t> = []
    /// The app each helper process belongs to.
    @ObservationIgnored private var parents: [pid_t: pid_t] = [:]
    /// Set by a click outside of an open pill panel. macOS closes such a panel only for a click in its own top bar.
    @ObservationIgnored private var wantsClose = false
    @ObservationIgnored private var outside: [Any] = []
    /// When each step of the last opening was done, for the test report.
    @ObservationIgnored private(set) var trace: [String] = []
    @ObservationIgnored private var clickedAt = Date.now
    private func mark(_ step: String) { trace.append("\(step) \(Int(-clickedAt.timeIntervalSinceNow * 1000)) ms") }

    /// The pointer rests on the icon: get the cover ready.
    func pointer(on icon: TrayIcon, _ inside: Bool) {
        guard inside, icon.symbol == nil, openID != icon.id else { CoverCamera.shared.rest(); return }
        if !icon.isProtected, let area = coverArea(icon, .normal) { CoverCamera.shared.getReady(area) }
    }

    func open(_ icon: TrayIcon, _ click: Click, from anchor: Anchor) {
        guard isOn else { return }
        isOpening = true
        expecting?.cancel()
        expecting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.isOpening = false }
        }
        if icon.pillOwner != nil {
            PillPanel.shared.changed = { [weak self] in self?.openID = $0 }
            if PillPanel.shared.clicked(icon, from: anchor) { return }          // otherwise there is only one desktop
        }
        openHere(icon, click, from: anchor)
    }

    private func openHere(_ icon: TrayIcon, _ click: Click, from anchor: Anchor) {
        parents = [:]
        // The open window may belong to another icon of the same app. Then this click opens, and does not close.
        let isOther = openID.map { $0 != icon.id && $0.split(separator: "#").first == icon.id.split(separator: "#").first } ?? false
        let before = isOther ? [] : panels(of: icon)
        (trace, clickedAt) = ([], .now)
        if before.isEmpty {
            // The same mouse click may just have closed the window, because it was a click outside of it.
            if let seen, seen.id == icon.id, seen.at.timeIntervalSinceNow > -0.35 { return }
            seen = (icon.id, .now)
        }
        let clicked = clickedAt
        Task {
            guard isOn, clickedAt == clicked else { return }
            if let open = before.first { await close(open, of: icon, click); return }
            if icon.pillOwner != nil, let other = openID, other.hasPrefix("pill:") {       // one of Apple's panels at a time
                wantsClose = true
                for _ in 0..<80 where openID == other { try? await Task.sleep(for: .milliseconds(20)) }
            }
            guard isOn, clickedAt == clicked else { return }
            let number = UUID()
            watcher[icon.pid] = number
            let watch = icon.pillOwner == nil ? watchWindows(of: icon.pid, number: number) : nil    // subscribe before the click
            var cover: StillCover?
            defer {
                cover?.lift()
                watch?.stop()
                if watcher[icon.pid] == number {
                    watcher[icon.pid] = nil
                    rests[icon.pid] = nil
                    changed.remove(icon.pid)
                    if icon.pillOwner != nil { stopWatchingOutside() }
                }
            }
            if !icon.isProtected, let area = coverArea(icon, click) { cover = await CoverCamera.shared.cover(area) }
            guard watcher[icon.pid] == number else { return }
            mark("cover")
            // Two icons of one app can share a window. It hangs above UniBar now, and counts again as soon as the app takes it to the top.
            let old = Set(windows(of: icon).filter { !(isOther && placed.contains($0.id) && !$0.hangs) }.map(\.id))
            TopBarHider.shared.hide { !self.panels(of: icon).isEmpty }
            if icon.pillOwner == nil { await Self.press(icon, click) } else { await openPill(icon, number: number) }
            guard watcher[icon.pid] == number else { return }
            mark("pressed")
            if click == .right { watchForNothing(icon) }
            if icon.pillOwner != nil { watchOutside(icon) }
            await follow(icon, click, ignoring: old, from: anchor, cover: cover, watch: watch)
        }
    }

    /// Some apps ignore right clicks. After the time in which every other app has long answered, UniBar's own menu may come.
    private func watchForNothing(_ icon: TrayIcon) {
        let clicked = clickedAt
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard isOn, clickedAt == clicked else { return }
            guard !trace.contains(where: { $0.hasPrefix("open") }) else { nothingOpened = nil; return }
            nothingOpened?(icon.id)
        }
    }

    /// The app itself tells when one of its windows opens, moves or changes its size, so UniBar never has to wait for its next look.
    private func watchWindows(of pid: pid_t, number: UUID) -> AXWatch {
        let watch = AXWatch(pid: pid) { [weak self] _, _ in
            guard let self, watcher[pid] == number else { return }
            changed.insert(pid)
            rests[pid]?.cancel()
        }
        watch.listenToWindows(of: pid)
        return watch
    }

    private static func press(_ icon: TrayIcon, _ click: Click) async {
        if icon.pillOwner != nil {
            // A pill is a button of macOS itself, and it is pressed exactly once: a second press closes its panel again.
            // No made-up mouse click here, because macOS 27.3 is reported to show live pills wrongly after those.
            if let pill = await pill(icon) { _ = await AXClient.shared.press(pill) }
            return
        }
        if !IconClick.click(icon.frame, right: click == .right, option: click == .option) { _ = await AXClient.shared.press(icon.node) }
    }

    private func watchOutside(_ icon: TrayIcon) {
        stopWatchingOutside()
        let downs: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let number = watcher[icon.pid]
        let check: @MainActor () -> Void = { [weak self] in
            guard let self, watcher[icon.pid] == number else { return }
            let point = NSEvent.mouseLocation, isInCopy = LiveCopy.shared.contains(point)
            let isInPanel = panels(of: icon).contains { LivePicture.flipped($0.frame).contains(point) && $0.frame.height < 700 || shownPart.contains(point) }
            if !isInCopy, !isInPanel { wantsClose = true }
        }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: downs, handler: { _ in Task { @MainActor in check() } }) { outside.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: downs, handler: { event in check(); return event }) { outside.append(m) }
    }
    private func stopWatchingOutside() {
        outside.forEach(NSEvent.removeMonitor)
        outside = []
        wantsClose = false
        shownPart = .zero
    }

    /// Every desktop has its own top bar with its own pills, and a pill opens its panel on its own desktop. The first time UniBar
    /// has to try, and closes a panel that opened elsewhere at once. After that it knows the right bar.
    private func openPill(_ icon: TrayIcon, number: UUID) async {
        guard let owner = icon.pillOwner else { return }
        for strip in IconClick.strips(at: icon.frame).prefix(4) {
            guard watcher[icon.pid] == number else { return }
            guard let pill = await AXClient.shared.pill(of: owner, agent: icon.pid, strip: strip.id) else { continue }
            mark("found")
            let before = await IconClick.pillPanels(icon.pid)
            guard watcher[icon.pid] == number else { return }
            _ = await AXClient.shared.press(pill)
            guard let panel = await IconClick.newPanel(icon.pid, besides: before) else { continue }
            guard watcher[icon.pid] == number else { return }
            if IconClick.learn(strip.id, from: panel) {
                // If the panel does not show without its bar, the bar comes up too, invisibly.
                for _ in 0..<6 {
                    guard watcher[icon.pid] == number, !IconClick.isOnScreen(panel) else { return }
                    try? await Task.sleep(for: .milliseconds(20))
                }
                if watcher[icon.pid] == number, !IconClick.isOnScreen(panel) { TopBarReveal.shared.show { !self.panels(of: icon).isEmpty } }
                return
            }
            _ = await AXClient.shared.press(pill)
        }
    }

    /// The pill on the desktop in use.
    static func pill(_ icon: TrayIcon) async -> AXNode? {
        guard let owner = icon.pillOwner else { return nil }
        return await AXClient.shared.pill(of: owner, agent: icon.pid, strip: IconClick.strip(at: icon.frame)?.id)
    }

    /// A second click closes the window, also when the app itself does not.
    private func close(_ panel: Panel, of icon: TrayIcon, _ click: Click) async {
        if icon.pillOwner != nil { wantsClose = true; return }          // its watcher closes it, exactly once
        let clicked = clickedAt
        await Self.press(icon, click)
        try? await Task.sleep(for: .milliseconds(300))
        guard isOn, clickedAt == clicked, panels(of: icon).contains(where: { $0.id == panel.id }),
              let node = await AXClient.shared.panel(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY), of: panel.pid),
              isOn, clickedAt == clicked else { return }
        await AXClient.shared.perform(node, kAXCancelAction)
    }

    // MARK: Where windows open

    private func key(_ icon: TrayIcon, _ click: Click) -> String { click == .normal ? icon.id : "\(icon.id)/\(click.rawValue)" }

    private func coverArea(_ icon: TrayIcon, _ click: Click) -> CGRect? {
        // The hidden top bar can be a little above its display, and an icon without room beside it.
        let displays = NSScreen.screens.map { LivePicture.flipped($0.frame) }
        guard let index = CoverRule.display(of: icon.frame, among: displays) else { return nil }
        let display = displays[index]
        let last = Self.rect(Learned.shared.openPlaces[key(icon, click)]).flatMap { $0.intersects(display) ? $0 : nil }
        return CoverRule.area(below: icon.frame, last: last, display: display)
    }

    private static func rect(_ numbers: [Double]?) -> CGRect? {
        numbers.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
    }
    private static func numbers(_ frame: CGRect) -> [Double] { [frame.minX, frame.minY, frame.width, frame.height].map(Double.init) }

    // MARK: While something is open

    /// What UniBar knows about one window while it is open.
    private struct Watched {
        let opened: CGPoint
        var settled: CGSize?
        var tries = 0
        var triedAt = CGRect.null
        var isFixed = false
        /// The part of the window that can be seen, and when UniBar looked.
        var visible = CGRect.null
        var lookedAt = Date.distantPast
    }

    /// One opening, from the click until everything the app showed is closed.
    @MainActor private struct Session {
        let icon: TrayIcon
        let name: String
        let anchor: Anchor
        let cover: StillCover?
        let display: CGRect
        /// Windows hang between these two heights, measured from the top of the main display.
        let ceiling: CGFloat
        let floor: CGFloat
        let isKnownFixed: Bool
        var openedAt: Date?
        var sinceOpen: Double? { openedAt.map { -$0.timeIntervalSinceNow } }
        var known: [CGWindowID: Watched] = [:]
        var uncoverAt: Date?

        /// Where a window belongs. An invisible border does not count.
        func place(_ frame: CGRect) -> CGRect {
            let border = CopyPlace.border(of: frame, display: LivePicture.flipped(display)), size = frame.insetBy(dx: border, dy: border).size
            let x = min(max(anchor.frame.midX - size.width / 2, display.minX + 8), display.maxX - 8 - size.width)
            return CGRect(origin: CGPoint(x: x, y: max(ceiling, floor - size.height)), size: size).insetBy(dx: -border, dy: -border)
        }
    }

    /// Stays with the app for as long as something from its icon is open. Every window is moved down, and again when its size
    /// changes or the app puts it back. One that does not move is shown as a live copy instead, and UniBar remembers that.
    private func follow(_ icon: TrayIcon, _ click: Click, ignoring old: Set<CGWindowID>, from anchor: Anchor, cover: StillCover?, watch: AXWatch?) async {
        let pid = icon.pid, display = anchor.screen?.frame ?? .zero, main = NSScreen.screens.first?.frame.maxY ?? 0
        var session = Session(icon: icon, name: key(icon, click), anchor: anchor, cover: cover, display: display, ceiling: main - display.maxY + 8,
                              floor: main - anchor.barTop - 8, isKnownFixed: Learned.shared.fixedWindows[icon.id] != nil)
        guard let number = watcher[pid] else { return }
        let start = Date.now, opensWindows = Learned.shared.openPlaces[key(icon, click)] != nil
        var owners: Set<pid_t> = [pid]
        defer {
            if watcher[pid] == number {
                owners.forEach { LiveCopy.shared.stop(pid: $0) }
                if openID == icon.id { openID = nil }
            }
            placed.subtract(session.known.keys)
        }
        while isOn {
            let age = -start.timeIntervalSinceNow
            // Look often in the first moment, and calmly after that.
            await rest(pid, age < 0.6 ? 12 : age < 1.5 ? 24 : 100)
            guard watcher[pid] == number else { return }
            let snapshot = await Self.snapshot()
            guard watcher[pid] == number else { return }
            let open = windows(of: icon, snapshot: snapshot).filter { !old.contains($0.id) && ($0.hangs || session.known[$0.id] != nil) }
            if session.openedAt == nil, !open.isEmpty { session.openedAt = .now; watch?.listenToWindows(of: pid) }
            if session.uncoverAt.map({ $0 < .now }) ?? !CoverRule.stays(sinceClick: age, sinceOpen: session.sinceOpen, opensWindows: opensWindows) { cover?.lift() }
            if open.isEmpty {
                if !session.known.isEmpty || age > CoverRule.follows(opensWindows: opensWindows) { return }
                continue
            }
            if wantsClose, icon.pillOwner != nil {
                // Its picture goes at once. Apple's panel takes almost a second to fold up behind the cover.
                LiveCopy.shared.fold(pid: open[0].pid)
                await Self.press(icon, click)
                for _ in 0..<24 {
                    guard watcher[pid] == number, open.contains(where: { IconClick.isOnScreen($0.id) }) else { return }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return
            }
            if openID != icon.id { openID = icon.id; mark("open") }
            placed.formUnion(open.map(\.id))
            owners.formUnion(open.map(\.pid))
            if open.contains(where: \.isPanel) { seen = (icon.id, .now) }
            Set(open.map(\.pid)).forEach { LiveCopy.shared.keep(only: Set(open.map(\.id)), pid: $0) }
            for panel in open {
                guard watcher[pid] == number else { return }
                await handle(panel, &session, number: number)
            }
        }
    }

    private func rest(_ pid: pid_t, _ milliseconds: Int) async {
        let floor = ContinuousClock.now + .milliseconds(12)
        if changed.remove(pid) == nil {
            let rest = Task { _ = try? await Task.sleep(for: .milliseconds(milliseconds)) }
            rests[pid] = rest
            await rest.value
            changed.remove(pid)
        }
        if floor > .now { try? await Task.sleep(until: floor, clock: .continuous) }
    }

    private func handle(_ panel: Panel, _ session: inout Session, number: UUID) async {
        session.cover?.rise(above: panel.layer)
        let isFirst = session.known.isEmpty || session.known.count == 1 && session.known[panel.id] != nil
        if session.known[panel.id] == nil, isFirst { remember(panel.frame, as: session.name, in: \.openPlaces) }
        var state = session.known[panel.id] ?? Watched(opened: panel.frame.origin)
        let place = session.place(panel.frame)
        defer { session.known[panel.id] = state }
        if session.icon.pillOwner != nil, !state.isFixed {
            // macOS does not let the panels of its pills be moved, so there is nothing to try.
            let part = await Self.visible(panel, display: LivePicture.flipped(session.display))
            guard watcher[session.icon.pid] == number, part.height < panel.frame.height - 40 else { return }      // not drawn yet
            (state.visible, state.lookedAt) = (part, .now)
            state.isFixed = !session.icon.isProtected
            shownPart = LivePicture.flipped(part)
            if session.icon.isProtected { return }                           // the list of apps that control others: always the real one
        }
        if state.isFixed {
            await showCopy(panel, &state, &session, number)
            return
        }
        switch PanelRule.step(frame: panel.frame, place: place, settled: state.settled, opened: state.opened) {
        case .leave: break
        case .settle:
            if state.settled == nil {
                if session.isKnownFixed, isFirst { Learned.shared.fixedWindows[session.icon.id] = nil }      // the app has learned to move
                // Many apps fill their window right after it opens and jump back once. The cover hides that too.
                if session.uncoverAt == nil { session.uncoverAt = .now.addingTimeInterval(CoverRule.hold(jumps: Learned.shared.jumping[session.icon.id] != nil)) }
            }
            session.cover?.trim(above: place.minY - 24)          // each time, because a window that grows also reaches higher
            if state.settled == nil { mark("in place") }
            state.settled = panel.frame.size
        case .move:
            if state.settled != nil, isFirst, CoverRule.isJump(sinceOpen: session.sinceOpen ?? 0) {
                remember(panel.frame, as: session.icon.id, in: \.jumping)
                if let at = session.uncoverAt, at > .now { session.uncoverAt = .now.addingTimeInterval(CoverRule.hold(jumps: true)) }
            }
            if state.triedAt == panel.frame { state.tries += 1 } else { state.tries = 1; state.triedAt = panel.frame }
            if state.tries > (session.isKnownFixed ? 2 : 20) {
                if isFirst { remember(panel.frame, as: session.icon.id, in: \.fixedWindows) }
                state.isFixed = true
            } else if PanelRule.mayMove(panel.frame, display: LivePicture.flipped(session.display), isPressed: NSEvent.pressedMouseButtons != 0,
                                        hasSettled: state.settled != nil) {
                await move(panel, to: place.origin, for: session.icon.pid, number: number)
            }
        }
    }

    private func showCopy(_ panel: Panel, _ state: inout Watched, _ session: inout Session, _ number: UUID) async {
        if state.lookedAt.timeIntervalSinceNow < (state.visible.size == panel.frame.size ? -3 : -0.4) || !panel.frame.contains(state.visible) {
            state.visible = await Self.visible(panel, display: LivePicture.flipped(session.display))
            guard watcher[session.icon.pid] == number else { return }
            state.lookedAt = .now
        }
        let part = state.visible
        LiveCopy.shared.show(panel.id, pid: panel.pid, layer: panel.layer, at: .init(window: panel.frame, real: part, place: session.place(part)),
                             anchor: session.anchor)
        if session.uncoverAt == nil, LiveCopy.shared.isReady(panel.id) { session.uncoverAt = .now; mark("shown") }
    }

    /// Leaves out invisible borders and empty parts.
    private static func visible(_ panel: Panel, display: CGRect) async -> CGRect {
        let border = CopyPlace.border(of: panel.frame, display: display), id = panel.id
        if border > 0 { return panel.frame.insetBy(dx: border, dy: border) }
        let content = await WindowCamera.picture(of: id, urgent: true).flatMap(WindowPreview.content)
        return CopyPlace.visible(frame: panel.frame, content: content, grid: 220)
    }

    private func move(_ panel: Panel, to point: CGPoint, for pid: pid_t, number: UUID) async {
        guard let node = await AXClient.shared.panel(at: CGPoint(x: panel.frame.midX, y: panel.frame.midY), of: panel.pid),
              watcher[pid] == number else { return }
        await AXClient.shared.move(node, to: point)
    }

    private func remember(_ frame: CGRect, as name: String, in path: ReferenceWritableKeyPath<Learned, [String: [Double]]>) {
        Learned.shared[keyPath: path][name] = Self.numbers(frame)
    }

    // MARK: The windows of an app

    private struct Panel: Sendable { var id: CGWindowID; var pid: pid_t; var frame: CGRect; var layer: Int; var hangs: Bool; var isPanel: Bool { layer > 0 } }

    /// The panel of a pill opens right below it and comes from macOS. A notification that arrives at the same moment does not count.
    private static func canBelong(_ frame: CGRect, _ pid: pid_t, to pill: TrayIcon) -> Bool {
        guard abs(frame.midX - pill.frame.midX) < 350, let app = NSRunningApplication(processIdentifier: pid) else { return false }
        return app.bundleIdentifier != "com.apple.notificationcenterui" && app.bundleURL?.path.hasPrefix("/System/") == true
    }

    /// The panels and menus from this app's icon that are open now.
    private func panels(of icon: TrayIcon) -> [Panel] {
        windows(of: icon).filter { $0.isPanel && (placed.contains($0.id) || $0.hangs && icon.pillOwner == nil) }
    }

    /// Some apps draw their window in a helper process.
    private func parent(of pid: pid_t) -> pid_t {
        if let known = parents[pid] { return known }
        let owner = PrivateCalls.responsible(for: pid) ?? pid
        parents[pid] = owner
        return owner
    }

    private func windows(of icon: TrayIcon, snapshot: [Panel]? = nil) -> [Panel] {
        let displays = NSScreen.screens.map { LivePicture.flipped($0.frame) }
        return (snapshot ?? Self.visibleWindows()).compactMap { panel in
            let pid = panel.pid
            if icon.pillOwner != nil {
                guard placed.contains(panel.id) || Self.canBelong(panel.frame, pid, to: icon) else { return nil }
            } else if pid != icon.pid, panel.layer <= 0 || (parent(of: pid) != icon.pid && parent(of: icon.pid) != pid) { return nil }
            var result = panel
            result.hangs = displays.contains { PanelRule.hangs(panel.frame, display: $0) && $0.intersects(panel.frame) }
            return result
        }
    }

    @concurrent nonisolated private static func snapshot() async -> [Panel] { visibleWindows() }

    nonisolated private static func visibleWindows() -> [Panel] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(),
                  let layer = window[kCGWindowLayer as String] as? Int, layer >= 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, let box = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box), frame.width > 40, frame.height > 20 else { return nil }
            return Panel(id: id, pid: pid, frame: frame, layer: layer, hangs: false)
        }
    }
}

extension TrayIcon {
    /// macOS's list of apps that control others: always the real panel.
    var isProtected: Bool { pillOwner.map(LivePill.isProtected) ?? false }
}
