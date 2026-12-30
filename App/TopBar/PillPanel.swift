import AppKit
import ApplicationServices
import UniBarCore

/// Shows the real panel of one of macOS's pills right above UniBar. macOS does not let that panel be moved, but every desktop has
/// its own top bar with the same pills. So UniBar opens the panel on a desktop that is not showing, where nobody sees it, and
/// shows its picture here, once a second and right after every click. Clicks press the real buttons. The pictures stay far below
/// what macOS takes for a recording, because during one it pushes other pills out of its bar.
///
/// There is one panel on the screen, used again and again, and one worker that does everything in order. So quick clicks can
/// never open two, and Apple's panel, which folds up slowly, stays ready for a minute and comes back at once.
@MainActor final class PillPanel {
    static let shared = PillPanel()

    /// Apple's panel of one pill, open on a hidden desktop.
    private struct Real {
        let icon: TrayIcon
        let pill: AXNode
        let id: CGWindowID
        let frame: CGRect
        let node: AXNode?
        /// The part that can be seen: at first sight, and exactly.
        var rough = CGRect.null, part = CGRect.null
    }
    private var reals: [String: Real] = [:]
    private var folding: [String: Task<Void, Never>] = [:]

    private(set) var shownID: String?
    private var wanted: (icon: TrayIcon, anchor: Anchor, at: Date)?
    private var worker: Task<Void, Never>?
    private var loop: Task<Void, Never>?
    private var anchor: Anchor?
    private var monitors: [Any] = []
    private var closedBy = (id: "", event: -1)
    /// Tells which pill is open, for its mark in the bar.
    var changed: (String?) -> Void = { _ in }
    /// The last steps, for the test report and for the log when something fails.
    private(set) var trace: [String] = []

    private var spaceWatch: NSObjectProtocol?
    private let panel = BarPanel()
    private let surface = PillSurface()
    /// Only window announcements between pressing a pill and finding its panel can be useful.
    private var heard: [AXNode]?
    private var ear: (pid: pid_t, watch: AXWatch)?
    private var held: AXClient.Control?
    private var holding: Task<Void, Never>?
    private var dragging: Task<Void, Never>?
    private var releasing: Task<Void, Never>?
    private var session = UUID()
    private var slidAt = Date.distantPast
    /// Escape closes the panel. The keyboard stays with the user's app, so the key is taken only while the panel shows.
    private lazy var escape = HotKey(id: 21) { [weak self] in self?.hide("Escape") }
    private var failedAt = Date.distantPast

    private init() {
        let glass = NSGlassEffectView()
        glass.cornerRadius = 24
        glass.contentView = surface
        surface.click = { [weak self] in self?.click($0, $1) }
        panel.contentView = glass
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = false          // said explicitly, or clicks can fall through to what is behind
        panel.alphaValue = 0
        // On another desktop the panels that wait there out of sight would show.
        spaceWatch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.stop("another desktop") }
        }
    }

    // MARK: What the user does

    /// A click on a pill. Returns false when there is no second desktop to open its panel on.
    func clicked(_ icon: TrayIcon, from anchor: Anchor) -> Bool {
        guard IconClick.hiddenStrip(icon.pid) != nil else { return false }
        // The mouse button going down on the pill has just closed its panel. The same click must not open it again.
        let now = NSApp.currentEvent.flatMap { [.leftMouseUp, .leftMouseDown].contains($0.type) ? $0.eventNumber : nil }
        if closedBy.id == icon.id, closedBy.event == now { closedBy.event = -1; return true }
        if shownID == icon.id || wanted?.icon.id == icon.id { hide("its pill was clicked"); return true }
        hide("another pill")
        listen(icon.pid)
        wanted = (icon, anchor, .now)
        changed(icon.id)
        if worker == nil { worker = Task { await work(); worker = nil } }
        return true
    }

    /// For everything else that opens. It must not touch the window of an app's own icon.
    func hideIfOpen(_ why: String) { if shownID != nil || wanted != nil { hide(why) } }

    func hide(_ why: String) {
        if shownID != nil || wanted != nil { trace.append("closed: " + why) }
        session = UUID()
        cancelGesture()
        wanted = nil
        changed(nil)
        guard let id = shownID else { return }
        shownID = nil
        loop?.cancel()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        escape.remove()
        fade(to: 0)
        foldLater(id)
    }

    /// For the end of UniBar, and before the hidden desktop comes to the front.
    func stop(_ why: String = "UniBar stops") {
        hide(why)
        ear?.watch.stop()
        ear = nil
        heard = nil
        folding.values.forEach { $0.cancel() }
        folding = [:]
        for real in reals.values where IconClick.frame(of: real.id) != nil { Task { _ = await AXClient.shared.press(real.pill) } }
        reals = [:]
    }

    // MARK: The worker

    private func work() async {
        while let next = wanted {
            trace = []
            let request = session
            let real = await open(next.icon, request: request)
            guard session == request else { continue }
            mark("ready", next.at)
            wanted = nil
            guard let real else {
                NSLog("UniBar: %@ did not open: %@", next.icon.id, trace.joined(separator: ", "))
                changed(nil)
                let isAway = trace.contains("no pill"), again = failedAt.timeIntervalSinceNow > -60
                failedAt = .now
                await explain(next.anchor, isAway ? "macOS puts this away while the screen is recorded"
                    : again ? "Use the macOS menu bar for this" : "macOS did not open this. Click again.")
                continue
            }
            anchor = next.anchor
            shownID = real.icon.id
            watch()
            follow(real.icon.id, next.at)
        }
    }

    /// During a recording macOS takes pills out of a full top bar, and then their panels cannot be opened by anyone.
    private func explain(_ anchor: Anchor, _ text: String) async {
        let place = NSPoint(x: anchor.frame.midX, y: anchor.barTop + HoverLabel.gap)
        HoverLabel.shared.show(text, for: "pill-away", at: place)
        try? await Task.sleep(for: .seconds(2))
        HoverLabel.shared.hide("pill-away")
    }

    /// Apple's panel of this pill: the one that is still open, or a new one.
    private func open(_ icon: TrayIcon, request: UUID) async -> Real? {
        if let task = folding.removeValue(forKey: icon.id) { task.cancel() }
        if let known = reals[icon.id] {
            if IconClick.frame(of: known.id) != nil, !IconClick.isShowing(known.id) { trace.append("still open"); return known }
            reals[icon.id] = nil
        }
        guard let owner = icon.pillOwner else { return nil }
        for _ in 0..<3 {
            guard session == request else { return nil }
            guard let strip = IconClick.hiddenStrip(icon.pid), let pill = await AXClient.shared.pill(of: owner, agent: icon.pid, strip: strip) else {
                trace.append("no pill")
                return nil
            }
            guard session == request else { return nil }
            let before = await IconClick.pillPanels(icon.pid)
            guard session == request else { return nil }
            heard = []
            defer { heard = nil }
            _ = await AXClient.shared.press(pill)
            guard let id = await IconClick.newPanel(icon.pid, besides: before), let frame = IconClick.frame(of: id) else {
                guard session == request else { return nil }
                // The press has folded up a panel that was open already. Once that is gone, the next press opens a new one.
                trace.append("was open")
                await gone(before, request: request)
                continue
            }
            if session != request || IconClick.learn(strip, from: id) {             // it opened on the desktop in use: now UniBar knows the right bar
                trace.append("other desktop")
                _ = await AXClient.shared.press(pill)
                continue
            }
            var node: AXNode?
            for _ in 0..<15 where node == nil && session == request {
                if let heard, !heard.isEmpty { node = await AXClient.shared.window(id, heard) }
                if node == nil { try? await Task.sleep(for: .milliseconds(10)) }
            }
            try? await Task.sleep(for: .milliseconds(30))         // until something is drawn, so the first picture is not empty
            guard session == request else {
                if IconClick.frame(of: id) != nil { _ = await AXClient.shared.press(pill) }
                return nil
            }
            if node == nil { trace.append("no buttons") }
            if let node { ear?.watch.add([node], [kAXUIElementDestroyedNotification]) }
            let real = Real(icon: icon, pill: pill, id: id, frame: frame, node: node)
            reals[icon.id] = real
            return real
        }
        return nil
    }

    private func gone(_ panels: Set<CGWindowID>, request: UUID) async {
        for _ in 0..<24 {
            guard session == request, panels.contains(where: { IconClick.frame(of: $0) != nil }) else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func foldLater(_ id: String) {
        folding[id]?.cancel()
        folding[id] = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, shownID != id, wanted?.icon.id != id else { return }
            folding[id] = nil
            // Apple closes some panels itself, for example after "Settings". Pressing the pill then would open it again.
            if let real = reals.removeValue(forKey: id), IconClick.frame(of: real.id) != nil { _ = await AXClient.shared.press(real.pill) }
        }
    }

    /// macOS announces every new window of its menu bar process, also those on other desktops. Called as soon as there is a pill.
    func listen(_ pid: pid_t) {
        guard ear?.pid != pid else { return }
        if ear != nil { stop("menu bar restarted") }
        let watch = AXWatch(pid: pid) { [weak self] name, node in
            guard let self, ear?.pid == pid else { return }
            if name == kAXUIElementDestroyedNotification {
                if let id = shownID, let real = reals[id], real.node == node { checkForClose(real) }
            } else if let count = heard?.count {
                if count >= 64 { heard?.removeFirst() }
                heard?.append(node)
            }
        }
        ear = (pid, watch)
        watch.add([AXNode(element: AXUIElementCreateApplication(pid))], [kAXWindowCreatedNotification])
    }

    private func mark(_ step: String, _ start: Date) { trace.append("\(step) \(Int(-start.timeIntervalSinceNow * 1000)) ms") }

    // MARK: The picture

    /// Apple closes some panels itself, for example after "Settings".
    @discardableResult private func checkForClose(_ real: Real) -> Bool {
        guard IconClick.frame(of: real.id) == nil else { return false }
        hide("Apple closed it")
        reals[real.icon.id] = nil
        return true
    }

    private func follow(_ id: String, _ start: Date) {
        loop?.cancel()
        nextAt = .now
        isPoked = false
        loop = Task { [weak self] in
            var count = 0, empty = 0
            while !Task.isCancelled {
                guard let self, shownID == id, let real = reals[id], !checkForClose(real) else { return }
                // If the panel sends no close event, check between pictures. A click schedules a picture 180 ms ahead.
                let wait = nextAt.timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(min(wait, isPoked ? 0.025 : 0.15)))
                    continue
                }
                let isUrgent = count < 2 || isPoked
                isPoked = false
                nextAt = .now.addingTimeInterval(count == 0 ? 0.35 : 1)
                let image = await WindowCamera.picture(of: real.id, sharp: true, urgent: isUrgent)
                guard !Task.isCancelled, shownID == id else { return }
                if let image, let content = WindowPreview.content(of: image), draw(image, content, id, blends: count > 0) {
                    if count == 0 { mark("shown", start); fade(to: 1) }
                    count += 1
                    empty = 0
                } else {
                    empty += 1
                    nextAt = .now.addingTimeInterval(0.06)
                    if empty > 6 {
                        NSLog("UniBar: %@ did not show: %@", id, trace.joined(separator: ", "))
                        hide("no picture")
                        return
                    }
                }
            }
        }
    }
    private var nextAt = Date.now
    private var isPoked = false
    /// Something was pressed: show soon what it did.
    private func poke() {
        isPoked = true
        nextAt = .now.addingTimeInterval(0.18)
    }

    /// Cuts out the part that can be seen and puts it above the bar.
    private func draw(_ image: CGImage, _ content: CGRect, _ id: String, blends: Bool) -> Bool {
        guard var real = reals[id], let anchor, let screen = anchor.screen ?? NSScreen.main else { return false }
        let rough = CopyPlace.visible(frame: real.frame, content: content, grid: 220), scale = CGFloat(image.width) / real.frame.width
        func pixels(_ part: CGRect) -> CGRect {
            let local = part.offsetBy(dx: -real.frame.minX, dy: -real.frame.minY)
            return CGRect(x: local.minX * scale, y: local.minY * scale, width: local.width * scale, height: local.height * scale).integral
        }
        if real.rough.isNull || abs(rough.width - real.rough.width) > 6 || abs(rough.height - real.rough.height) > 6 {
            // The window is six times as high as its panel, so the first look is only good to a few points. The second one is exact.
            let near = rough.insetBy(dx: -4, dy: -6).intersection(real.frame)
            real.rough = rough
            real.part = CopyPlace.visible(frame: near, content: image.cropping(to: pixels(near)).flatMap(WindowPreview.content), grid: 220)
            reals[id] = real
        }
        guard let cut = image.cropping(to: pixels(real.part)) else { return false }
        if anchor.frame.width > 0 { middle = anchor.frame.midX; bottom = anchor.barTop + 8 }
        let x = min(max(middle - real.part.width / 2, screen.frame.minX + 8), screen.frame.maxX - 8 - real.part.width)
        let place = NSRect(x: x, y: bottom, width: real.part.width, height: real.part.height).integral
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if blends {
            let blend = CATransition()
            blend.duration = 0.25
            surface.picture.add(blend, forKey: "blend")
        }
        surface.picture.contents = cut
        CATransaction.commit()
        if panel.frame != place { panel.setFrame(place, display: true) }
        return true
    }
    private var middle: CGFloat = 0, bottom: CGFloat = 0

    private func fade(to alpha: CGFloat) {
        if alpha > 0 { panel.orderFrontRegardless() }
        panel.ignoresMouseEvents = alpha == 0
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = alpha > 0 ? 0.12 : 0.1
            panel.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { if self.shownID == nil { self.panel.orderOut(nil) } } })
    }

    // MARK: Clicks

    private func cancelGesture() {
        holding?.cancel()
        dragging?.cancel()
        releasing?.cancel()
        holding = nil
        dragging = nil
        releasing = nil
        held = nil
        slidAt = .distantPast
    }

    /// `point` is measured from the top left of the picture. A button acts when the mouse is let go on it, the timeline at once.
    private func click(_ point: CGPoint, _ phase: PillSurface.Phase) {
        guard let id = shownID, let real = reals[id], let node = real.node else { return }
        let spot = CGPoint(x: real.part.minX + point.x, y: real.part.minY + point.y)
        switch phase {
        case .down:
            cancelGesture()
            holding = Task {
                guard !Task.isCancelled else { return }
                let controls = await AXClient.shared.controls(in: node)
                guard !Task.isCancelled, let i = PanelHit.index(at: spot, in: controls.map(\.frame)) else { return }
                held = controls[i]
                if controls[i].isSlider { await slide(controls[i], to: spot.x) }
            }
        case .drag:
            guard let held, held.isSlider, slidAt.timeIntervalSinceNow < -0.08 else { return }
            dragging?.cancel()
            dragging = Task { await slide(held, to: spot.x) }
        case .up:
            guard let holding, releasing == nil else { return }
            dragging?.cancel()
            releasing = Task {
                await holding.value
                guard !Task.isCancelled, let held else { return }
                self.held = nil
                if held.isSlider { await slide(held, to: spot.x) } else if held.frame.insetBy(dx: -8, dy: -8).contains(spot) {
                    await AXClient.shared.pressControl(held.node)
                    if !Task.isCancelled { poke() }
                }
            }
        }
    }

    private func slide(_ slider: AXClient.Control, to x: CGFloat) async {
        guard !Task.isCancelled else { return }
        slidAt = .now
        await AXClient.shared.slide(slider, to: x)
        if !Task.isCancelled { poke() }
    }

    /// A click anywhere else closes it.
    private func watch() {
        let request = session
        let downs: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: downs, handler: { [weak self] _ in
            Task { @MainActor in if self?.session == request { self?.hide("a click in another app") } }
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: downs, handler: { [weak self] event in
            if let self, event.window !== panel {
                closedBy = (shownID ?? "", event.eventNumber)
                hide("a click elsewhere in UniBar")
            }
            return event
        }) { monitors.append(m) }
        _ = escape.register(keyCode: 53, modifiers: 0)
    }

    #if DEBUG
    var isSettled: Bool { worker == nil && wanted == nil }
    /// For the try-out: what a click could press.
    func buttons() async -> [(name: String, frame: CGRect)] {
        guard let id = shownID, let real = reals[id], let node = real.node else { return [] }
        return await AXClient.shared.controls(in: node).map { ($0.name, $0.frame.offsetBy(dx: -real.part.minX, dy: -real.part.minY)) }
    }
    func timeline() async -> (value: Double, high: Double, frame: CGRect)? {
        guard let id = shownID, let real = reals[id], let node = real.node,
              let slider = await AXClient.shared.controls(in: node).first(where: \.isSlider) else { return nil }
        let value = await AXClient.shared.real(slider.node, kAXValueAttribute), high = await AXClient.shared.real(slider.node, kAXMaxValueAttribute)
        return (value, high, slider.frame.offsetBy(dx: -real.part.minX, dy: -real.part.minY))
    }
    /// Sends a real mouse click through the panel, the way macOS does it. `point` is measured from the top left.
    func tap(_ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let spot = NSPoint(x: point.x, y: panel.frame.height - point.y)
            if let event = NSEvent.mouseEvent(with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { panel.sendEvent(event) }
        }
    }
    #endif
}

/// The picture of the panel. It takes the clicks.
final class PillSurface: NSView {
    enum Phase { case down, drag, up }
    let picture = CALayer()
    var click: (CGPoint, Phase) -> Void = { _, _ in }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        picture.contentsGravity = .resize
        layer?.addSublayer(picture)
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        picture.frame = bounds
        CATransaction.commit()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { send(event, .down) }
    override func mouseDragged(with event: NSEvent) { send(event, .drag) }
    override func mouseUp(with event: NSEvent) { send(event, .up) }
    private func send(_ event: NSEvent, _ phase: Phase) {
        let point = convert(event.locationInWindow, from: nil)
        click(CGPoint(x: point.x, y: bounds.height - point.y), phase)
    }
}

extension AXClient {
    /// The panel with this window number, among the windows macOS has announced since the pill was pressed.
    func window(_ id: CGWindowID, _ heard: [AXNode]) -> AXNode? { heard.last { PrivateCalls.windowID(of: $0.element) == id } }

    func real(_ node: AXNode, _ attribute: String) -> Double { copy(node, attribute) as? Double ?? -1 }

    struct Control: Sendable { var node: AXNode; var name: String; var frame: CGRect; var isSlider: Bool }

    /// The buttons and sliders of a panel.
    func controls(in window: AXNode) -> [Control] {
        var found: [Control] = []
        func walk(_ node: AXNode, _ depth: Int) {
            for child in children(node) {
                guard !Task.isCancelled else { return }
                let role = text(child, kAXRoleAttribute)
                if role == kAXButtonRole || role == kAXSliderRole, let place = frame(child) {
                    found.append(Control(node: child, name: text(child, kAXDescriptionAttribute) ?? "", frame: place, isSlider: role == kAXSliderRole))
                } else if depth < 10 { walk(child, depth + 1) }
            }
        }
        walk(window, 0)
        return found
    }

    func pressControl(_ node: AXNode) {
        if !Task.isCancelled { _ = press(node) }
    }

    func slide(_ slider: Control, to x: CGFloat) {
        guard !Task.isCancelled else { return }
        let low = copy(slider.node, kAXMinValueAttribute) as? Double ?? 0, high = copy(slider.node, kAXMaxValueAttribute) as? Double ?? 1
        guard !Task.isCancelled else { return }
        AXUIElementSetAttributeValue(slider.node.element, kAXValueAttribute as CFString, PanelHit.value(at: x, in: slider.frame, from: low, to: high) as CFNumber)
    }
}
