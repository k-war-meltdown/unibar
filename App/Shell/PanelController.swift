import AppKit
import SwiftUI
import UniBarCore

/// Lets the first click work, although UniBar is never the active app.
final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The transparent window area plus the glass. A click in the strip below the glass counts for the item above it.
final class BarContainerView: NSView {
    var geometry: BarGeometry
    let glass = NSGlassEffectView()
    private let content: NSView
    private var material: BarGlass?
    var onExit: () -> Void = {}
    var onMove: (NSPoint) -> Void = { _ in }
    var onMenu: (Anchor) -> Void = { _ in }

    init(geometry: BarGeometry, content: NSView) {
        self.geometry = geometry
        self.content = content
        super.init(frame: NSRect(origin: .zero, size: geometry.panel.size))
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    /// Glass follows the user's own glass setting in macOS by itself. A plain bar has no glass at all.
    func show(_ new: BarGlass) {
        guard new != material else { return }
        let old = material
        material = new
        glass.style = new == .clear ? .clear : .regular
        if new == .plain {
            glass.contentView = nil
            glass.removeFromSuperview()
            content.translatesAutoresizingMaskIntoConstraints = true        // the glass had taken over its size
            addSubview(content)
        } else if old == nil || old == .plain {
            content.removeFromSuperview()
            addSubview(glass)
            glass.contentView = content
        }
    }
    func place(_ frame: NSRect, corner: CGFloat) {
        glass.frame = frame
        glass.cornerRadius = corner
        if material == .plain { content.frame = frame }
    }

    /// Slides the whole bar out of its window, or back in. Only the picture moves: macOS animates it outside of UniBar, so a busy
    /// moment cannot make it stutter, and clicks and menus already have their final places. It can turn around at any time.
    func slide(away: Bool, duration: Double, done: @escaping @MainActor () -> Void) {
        guard let layer else { done(); return }
        let depth = geometry.panel.height + 8          // the glass has a soft edge
        let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        let to = CATransform3DMakeTranslation(0, away ? -depth : 0, 0)
        let time = AutoHide.duration(duration, distance: abs(to.m42 - from.m42) / depth)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { done() } }
        layer.sublayerTransform = to
        layer.removeAnimation(forKey: "slide")
        if time > 0, from.m42 != to.m42 {
            let move = CABasicAnimation(keyPath: "sublayerTransform")
            move.fromValue = NSValue(caTransform3D: from)
            move.toValue = NSValue(caTransform3D: to)
            move.duration = time
            // In: fast at first, then it settles gently. Out: it leaves softly.
            move.timingFunction = away ? CAMediaTimingFunction(name: .easeInEaseOut) : CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            move.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            layer.add(move, forKey: "slide")
        }
        CATransaction.commit()
    }

    /// Clicks at the edges land on the nearest item: items leave 4 points free above and below, and 8 at the ends.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let spot = geometry.itemPoint(point) else { return nil }
        return super.hitTest(spot) ?? self
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { onMove(NSEvent.mouseLocation) }
    override func mouseMoved(with event: NSEvent) { onMove(NSEvent.mouseLocation) }
    override func mouseExited(with event: NSEvent) { onExit() }
    override func rightMouseDown(with event: NSEvent) {
        let spot = NSView(frame: NSRect(origin: convert(event.locationInWindow, from: nil), size: NSSize(width: 1, height: 1)))
        addSubview(spot)
        let anchor = Anchor()
        anchor.view = spot
        onMenu(anchor)
        Task { try? await Task.sleep(for: .seconds(1)); spot.removeFromSuperview() }
    }
}

/// One bar for each display.
@MainActor final class PanelController {
    @MainActor private final class Bar {
        let panel = BarPanel()
        let layout: BarLayout
        let container: BarContainerView
        var display = NSRect.zero
        /// The bar comes and goes: the user wants that everywhere, or its display shows a full-screen app.
        var hides = false
        var isFull = false
        var rule = AutoHide(showDelay: 0, hideDelay: 0)
        var waiting: Task<Void, Never>?
        var deadline: Double?

        func cancelWait() {
            waiting?.cancel()
            waiting = nil
            deadline = nil
        }
        /// Counts the slides, so the end of an old one changes nothing.
        var slides = 0
        var isSliding = false
        init(layout: BarLayout, container: BarContainerView) { self.layout = layout; self.container = container }
    }

    private let app: AppState
    private var bars: [CGDirectDisplayID: Bar] = [:]
    private var observers: [NSObjectProtocol] = []
    private var fullScreen: NSKeyValueObservation?
    private var lastShape: Shape?
    private var monitors: [Any] = []

    private struct Shape: Equatable {
        let size: BarSize
        let look: BarLook
        let edgeToEdge: Bool
        let side, bottom, roundness: Double
        let guardInFullScreen: Bool
        let material: BarGlass
        let autoHide: Bool
    }

    init(app: AppState) { self.app = app }

    func start() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.rebuild() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.checkHiding() }
        })
        fullScreen = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in Task { @MainActor in self?.checkHiding() } }
        followSettings()
        followLock()
    }

    /// Something has opened or closed. During a menu the pointer's events go to the menu alone, so this has to tell the bars.
    private func followLock() {
        let item = withObservationTracking {
            _ = (BarLock.shared.isLocked, ItemRegistry.shared.focused, app.tray.opener.openID, app.tray.opener.isOpening)
            return BarLock.shared.openItem
        } onChange: { [weak self] in Task { @MainActor in self?.followLock() } }
        // What opens from a hidden bar brings its bar along: a shortcut, VoiceOver, or a note.
        if let item, let id = ItemRegistry.shared.entries.first(where: { ObjectIdentifier($0.value.anchor) == item })?.key,
           let (display, bar) = bars.first(where: { id.hasPrefix("\($0.key)/") }), bar.rule.isHidden { call(display, bar) }
        followAll()
    }

    /// Rebuilds when a setting that changes the bar's shape changes.
    private func followSettings() {
        let shape = withObservationTracking {
            let s = app.settings.value
            return Shape(size: s.size, look: s.look, edgeToEdge: s.edgeToEdge, side: s.sideMargin, bottom: s.bottomMargin,
                         roundness: s.roundness, guardInFullScreen: s.guardInFullScreen, material: s.material, autoHide: s.autoHide)
        } onChange: { [weak self] in Task { @MainActor in self?.followSettings() } }
        // Settings are one observable value. Changes to pins, usage counts, etc. must not reposition panels.
        guard lastShape != shape else { return }
        let stays = lastShape?.autoHide == true && !shape.autoHide
        lastShape = shape
        rebuild()       // outside the tracking, or everything it reads would count as a setting
        if stays { app.keeper.checkAll() }
    }

    static func id(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    func rebuild() {
        let s = app.settings.value, metrics = app.settings.metrics
        switch s.look {
        case .automatic: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        let side = s.edgeToEdge ? 0 : s.sideMargin, bottom = s.edgeToEdge ? 0 : s.bottomMargin
        var seen: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let id = Self.id(of: screen) else { continue }
            seen.insert(id)
            let geometry = BarGeometry(display: screen.frame, height: metrics.barHeight, sideMargin: side, bottomMargin: bottom)
            let bar = bars[id] ?? make(id, geometry)
            bars[id] = bar
            bar.container.geometry = geometry
            bar.container.show(s.material)
            bar.container.place(geometry.glass, corner: s.touchesEdges ? 0 : metrics.corner)
            bar.display = screen.frame
            if bar.panel.frame != geometry.panel { bar.panel.setFrame(geometry.panel, display: true) }
            if bar.rule.isHidden, !bar.isSliding { bar.container.slide(away: true, duration: 0) {} }       // a new size has a new way out
            if bar.layout.width != geometry.glass.width { bar.layout.width = geometry.glass.width; bar.layout.update() }
        }
        for (id, bar) in bars where !seen.contains(id) {
            bar.layout.stop()
            bar.cancelWait()
            bar.panel.orderOut(nil)
            bars[id] = nil
        }
        checkHiding()
    }

    private func make(_ id: CGDirectDisplayID, _ geometry: BarGeometry) -> Bar {
        let layout = BarLayout(app: app, display: id, width: geometry.glass.width)
        // The display owns the bar's frame. Content updates must never resize its window.
        let host = FirstClickHost(rootView: BarView(app: app, display: id, layout: layout))
        host.sizingOptions = []
        let container = BarContainerView(geometry: geometry, content: host)
        let bar = Bar(layout: layout, container: container)
        container.onMenu = { [app] in ItemMenu.bar(app, above: $0) }
        container.onMove = { [weak self, weak bar] point in
            guard let self, let bar else { return }
            if bar.hides { follow(id, bar) }
            // The icons grow only when the bar stands still, or they would rise before it is there.
            if !bar.panel.isTucked, !bar.isSliding { DockLens.shared.moved(to: point, on: "\(id)/") }
        }
        container.onExit = { [weak self, weak bar] in
            DockLens.shared.left("\(id)/")
            if let bar { self?.follow(id, bar) }
        }
        bar.panel.contentView = container
        bar.panel.isMovable = false
        bar.panel.isMovableByWindowBackground = false
        bar.panel.ignoresMouseEvents = false      // said explicitly, or clicks fall through the transparent strip
        bar.panel.setFrame(geometry.panel, display: true)
        bar.panel.orderFrontRegardless()
        return bar
    }

    // MARK: Hiding

    private func isFullScreen(_ id: CGDirectDisplayID) -> Bool {
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        for display in PrivateCalls.displayDesktops() ?? [] {
            let name = display["Display Identifier"] as? String
            guard name == uuid || (name == "Main" && id == CGMainDisplayID()), let space = display["Current Space"] as? [String: Any] else { continue }
            return space["type"] as? Int == 4
        }
        return NSApp.currentSystemPresentationOptions.contains(.fullScreen)
    }

    /// Which bars come and go now. A full-screen app hides its bar at once, whatever the settings say.
    private func checkHiding() {
        var any = false
        for (id, bar) in bars {
            let full = isFullScreen(id), hides = full || app.settings.value.autoHide
            any = any || full
            let entersFull = full && !bar.isFull
            (bar.isFull, bar.hides) = (full, hides)
            if hides, !entersFull { follow(id, bar) } else {
                bar.cancelWait()
                let wasHidden = bar.rule.isHidden
                if hides { bar.rule.hide() } else { bar.rule.show(until: 0) }
                if wasHidden != bar.rule.isHidden { slide(id, bar) }
            }
        }
        watchPointer(bars.values.contains(where: \.hides))
        app.bars.wantTopBar(any && !app.settings.value.guardInFullScreen, for: "full screen")
    }

    /// Listens to the pointer only while a bar can hide. Nothing lies over the edge, so the user's app keeps its clicks there.
    private func watchPointer(_ isOn: Bool) {
        guard isOn == monitors.isEmpty else { return }
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        guard isOn else { return }
        let kinds: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseUp]
        if let other = NSEvent.addGlobalMonitorForEvents(matching: kinds, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.followAll() }
        }) { monitors.append(other) }
        if let own = NSEvent.addLocalMonitorForEvents(matching: kinds, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.followAll() }
            return event
        }) { monitors.append(own) }
    }

    private func followAll() { for (id, bar) in bars where bar.hides { follow(id, bar) } }

    /// Asks the rule what the pointer means for this bar, and looks again when the rule says so.
    private func follow(_ id: CGDirectDisplayID, _ bar: Bar) {
        guard bar.hides else { bar.cancelWait(); return }
        let s = app.settings.value, mouse = NSEvent.mouseLocation, now = ProcessInfo.processInfo.systemUptime
        // Without the setting, a full-screen app has UniBar's own times.
        bar.rule.setDelays(show: s.autoHide ? s.autoHideShowDelay : 0.15, hide: s.autoHide ? s.autoHideHideDelay : 0.6)
        // The user's own hiding reacts to the whole place of the bar. A full-screen app without it keeps that place for its own controls.
        let isAtEdge = AutoHide.isAtEdge(mouse, of: bar.display, isGuarded: app.bars.machine.guardRunning,
                                         barHeight: s.autoHide ? bar.panel.frame.height : 0)
        // Away from the edge a tucked bar only needs to clear a pending reveal.
        if bar.rule.isHidden, !isAtEdge {
            _ = bar.rule.update(.init(), isHeld: false, now: now)
            bar.cancelWait()
            return
        }
        let pointer = AutoHide.Pointer(isAtEdge: isAtEdge, isOverBar: bar.panel.frame.contains(mouse), isPressed: isAtEdge && NSEvent.pressedMouseButtons != 0,
                                       isPassage: isAtEdge && AutoHide.isPassage(mouse, of: bar.display, displays: bars.values.map(\.display)))
        let lock = BarLock.shared, opener = app.tray.opener
        let isHeld = lock.isLocked || lock.openItem != nil || ItemRegistry.shared.focused != nil || opener.openID != nil || opener.isOpening
        let wasHidden = bar.rule.isHidden, next = bar.rule.update(pointer, isHeld: isHeld, now: now)
        if wasHidden != bar.rule.isHidden { slide(id, bar) }
        guard let next else { bar.cancelWait(); return }
        // Movement outside the bar usually leaves the deadline unchanged.
        if let scheduled = bar.deadline, scheduled <= next, scheduled > now { return }
        bar.cancelWait()
        bar.deadline = next
        bar.waiting = Task { [weak self, weak bar] in
            // The main actor may have been busy since the pointer event. Sleep only
            // for the remaining delay, and never let a cancelled task clear its replacement.
            let remaining = next - ProcessInfo.processInfo.systemUptime
            if remaining > 0 {
                do { try await Task.sleep(for: .seconds(remaining), tolerance: .milliseconds(5)) }
                catch { return }
            }
            guard !Task.isCancelled, let bar, bar.deadline == next else { return }
            bar.deadline = nil
            bar.waiting = nil
            self?.follow(id, bar)
        }
    }

    /// Brings the picture to what the rule says.
    private func slide(_ id: CGDirectDisplayID, _ bar: Bar) {
        let away = bar.rule.isHidden, panel = bar.panel
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, duration = app.settings.value.autoHideDuration
        bar.slides += 1
        bar.isSliding = true
        panel.isTucked = away
        if away {
            let isBusyElsewhere = bars.values.contains { $0 !== bar && !$0.rule.isHidden && $0.panel.frame.contains(NSEvent.mouseLocation) }
            if !isBusyElsewhere {
                DockLens.shared.stop()
                HoverLabel.shared.hide()
                if app.showsAllApps && app.settings.value.autoExpandApps { app.showsAllApps = false }
            }
            hover(bar, nil)
        }
        let done: @MainActor () -> Void = { [weak self, weak bar, number = bar.slides] in
            guard let self, let bar, bar.slides == number else { return }
            bar.isSliding = false
            if away { bar.container.slide(away: true, duration: 0) {}; Self.fade(bar.panel, to: 0, duration: 0); return }
            app.snapper.barShown()
            let mouse = NSEvent.mouseLocation
            // A drag tells the items by itself, and no preview should open in the middle of it.
            guard bar.panel.frame.contains(mouse), NSEvent.pressedMouseButtons == 0 else { return }
            hover(bar, mouse)
            DockLens.shared.moved(to: mouse, on: "\(id)/")
        }
        if isStill {
            if !away { bar.container.slide(away: false, duration: 0) {} }
            Self.fade(panel, to: away ? 0 : 1, duration: min(duration, 0.15), done: done)
        } else {
            Self.fade(panel, to: 1, duration: 0)
            bar.container.slide(away: away, duration: duration, done: done)
        }
    }

    private static func fade(_ panel: NSPanel, to alpha: CGFloat, duration: Double, done: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            panel.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }

    /// Marks the item under the pointer. Nil takes every mark away.
    private func hover(_ bar: Bar, _ mouse: NSPoint?) {
        for name in ItemRegistry.shared.ordered(on: bar.panel) {
            guard let anchor = ItemRegistry.shared.entries[name]?.anchor, let view = anchor.view as? CatcherView else { continue }
            if let mouse { if anchor.touchFrame.contains(mouse) { view.refreshHover(true) } } else { view.refreshHover(false) }
        }
    }

    /// For the keyboard: the bar comes at once, and stays until what was opened has had its time.
    private func call(_ id: CGDirectDisplayID, _ bar: Bar) {
        guard bar.hides else { return }
        let wasHidden = bar.rule.isHidden
        bar.rule.show(until: ProcessInfo.processInfo.systemUptime + 1)
        if wasHidden { slide(id, bar) }
        follow(id, bar)
    }

    // MARK: Keyboard

    private var mainBar: Bar? {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return screen.flatMap(Self.id).flatMap { bars[$0] } ?? bars.values.first
    }

    /// Opens an item by its name on the display in use, for the keyboard shortcuts.
    func press(_ name: String) {
        guard let bar = mainBar, let id = bars.first(where: { $0.value === bar })?.key else { return }
        call(id, bar)
        Task {
            guard bars[id] === bar else { return }
            let registry = ItemRegistry.shared
            if let entry = registry.entries["\(id)/\(name)"] {
                Self.use(entry.anchor)
            } else if name == "launcher", let first = registry.ordered(on: bar.panel).first, let anchor = registry.entries[first]?.anchor {
                // The global shortcut still works when the launcher button is hidden.
                let center = PopoverCenter.shared
                center.isByKeyboard = true
                defer { center.isByKeyboard = false }
                center.toggle("launcher", from: anchor, keyboard: true) { LauncherView(app: app, anchor: anchor) }
            }
        }
    }

    /// Moves the keyboard to the bar: arrows and Tab move, Return or Up opens, Escape goes back.
    func focusKeyboard() {
        guard let bar = mainBar else { return }
        let registry = ItemRegistry.shared
        guard let first = registry.ordered(on: bar.panel).first else { return }
        if let id = bars.first(where: { $0.value === bar })?.key { call(id, bar) }
        bar.panel.makeKey()
        focus(first)
        bar.panel.lostKeyboard = { [weak self, weak bar] in if let bar { self?.endKeyboard(bar) } }       // a click somewhere else
        bar.panel.keyHandler = { [weak self, weak bar] event in
            guard let self, let bar, let focused = registry.focused else { return false }
            let items = registry.ordered(on: bar.panel)
            guard !items.isEmpty else { leaveKeyboard(bar); return true }
            let index = items.firstIndex(of: focused) ?? 0
            switch Int(event.keyCode) {
            case 123: focus(items[(index + items.count - 1) % items.count])
            case 124: focus(items[(index + 1) % items.count])
            case 48: focus(Self.group(from: index, in: items, isBack: event.modifierFlags.contains(.shift)))
            case 36, 49, 76, 126:                       // Up opens the menu, as in the Dock
                if let anchor = registry.entries[focused]?.anchor {
                    if let id = bars.first(where: { $0.value === bar })?.key { call(id, bar) }        // it stays until the item has opened
                    leaveKeyboard(bar)
                    let wantsMenu = event.keyCode == 126 || event.modifierFlags.contains(.control)
                    if wantsMenu, let menu = anchor.actions.options ?? anchor.actions.secondary { menu(anchor) } else if wantsMenu, anchor.actions.press == nil,
                        event.keyCode != 126 { ItemMenu.bar(app, above: anchor) } else { Self.use(anchor) }
                }
            case 125: break
            case 53: leaveKeyboard(bar)
            default: return false
            }
            return true
        }
    }

    /// Presses an item for the keyboard. What opens can be used with the keyboard, too.
    private static func use(_ anchor: Anchor) {
        PopoverCenter.shared.isByKeyboard = true
        defer { PopoverCenter.shared.isByKeyboard = false }
        (anchor.actions.click ?? anchor.actions.press)?(anchor)
    }

    private func focus(_ id: String) {
        ItemRegistry.shared.focused = id
        guard NSWorkspace.shared.isVoiceOverEnabled, let text = ItemRegistry.shared.entries[id]?.anchor.spoken else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    /// The first item of the next or the previous group.
    private static func group(from index: Int, in items: [String], isBack: Bool) -> String {
        func group(_ id: String) -> Substring { (id.split(separator: "/").last ?? "").prefix { $0 != "-" } }
        let now = group(items[index])
        guard isBack else { return (items.dropFirst(index) + items.prefix(index)).first { group($0) != now } ?? items[index] }
        guard let last = (items.prefix(index).reversed() + items.dropFirst(index).reversed()).first(where: { group($0) != now }) else { return items[index] }
        return items.first { group($0) == group(last) } ?? last
    }

    private func leaveKeyboard(_ bar: Bar) {
        endKeyboard(bar)
        bar.panel.orderOut(nil)               // gives the keyboard back to the user's app
        bar.panel.orderFrontRegardless()
    }

    private func endKeyboard(_ bar: Bar) {
        bar.panel.lostKeyboard = nil
        bar.panel.keyHandler = nil
        ItemRegistry.shared.focused = nil
        if let id = bars.first(where: { $0.value === bar })?.key { follow(id, bar) }
    }
}
