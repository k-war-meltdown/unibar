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

/// Notices the pointer resting at the bottom edge of a full-screen app.
final class EdgeView: NSView {
    var onRest: () -> Void = {}
    private var waiting: Task<Void, Never>?
    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) {
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { self?.onRest() }
        }
    }
    override func mouseExited(with event: NSEvent) { waiting?.cancel() }
}

/// One bar for each display.
@MainActor final class PanelController {
    @MainActor private final class Bar {
        let panel = BarPanel()
        let edge = BarPanel()
        let layout: BarLayout
        let container: BarContainerView
        var isAway = false
        var leaving: Task<Void, Never>?
        init(layout: BarLayout, container: BarContainerView) { self.layout = layout; self.container = container }
    }

    private let app: AppState
    private var bars: [CGDirectDisplayID: Bar] = [:]
    private var observers: [NSObjectProtocol] = []
    private var fullScreen: NSKeyValueObservation?
    private var lastShape: Shape?

    private struct Shape: Equatable {
        let size: BarSize
        let look: BarLook
        let edgeToEdge: Bool
        let side, bottom, roundness: Double
        let guardInFullScreen: Bool
        let material: BarGlass
    }

    init(app: AppState) { self.app = app }

    func start() {
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.rebuild() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.checkFullScreen() }
        })
        fullScreen = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in Task { @MainActor in self?.checkFullScreen() } }
        followSettings()
    }

    /// Rebuilds when a setting that changes the bar's shape changes.
    private func followSettings() {
        let shape = withObservationTracking {
            let s = app.settings.value
            return Shape(size: s.size, look: s.look, edgeToEdge: s.edgeToEdge, side: s.sideMargin, bottom: s.bottomMargin,
                         roundness: s.roundness, guardInFullScreen: s.guardInFullScreen, material: s.material)
        } onChange: { [weak self] in Task { @MainActor in self?.followSettings() } }
        // Settings are one observable value. Changes to pins, usage counts, etc. must not reposition panels.
        guard lastShape != shape else { return }
        lastShape = shape
        rebuild()       // outside the tracking, or everything it reads would count as a setting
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
            if !bar.isAway, bar.panel.frame != geometry.panel { bar.panel.setFrame(geometry.panel, display: true) }
            bar.edge.setFrame(NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: PointerGuard.edgeStrip),
                              display: false)
            if bar.layout.width != geometry.glass.width { bar.layout.width = geometry.glass.width; bar.layout.update() }
        }
        for (id, bar) in bars where !seen.contains(id) {
            bar.layout.stop()
            bar.panel.orderOut(nil)
            bar.edge.orderOut(nil)
            bars[id] = nil
        }
        checkFullScreen()
    }

    private func make(_ id: CGDirectDisplayID, _ geometry: BarGeometry) -> Bar {
        let layout = BarLayout(app: app, display: id, width: geometry.glass.width)
        // The display owns the bar's frame. Content updates must never resize its window.
        let host = FirstClickHost(rootView: BarView(app: app, display: id, layout: layout))
        host.sizingOptions = []
        let container = BarContainerView(geometry: geometry, content: host)
        let bar = Bar(layout: layout, container: container)
        container.onMenu = { [app] in ItemMenu.bar(app, above: $0) }
        container.onMove = { DockLens.shared.moved(to: $0, on: "\(id)/") }
        container.onExit = { [weak self, weak bar] in
            DockLens.shared.left("\(id)/")
            if let bar { self?.pointerLeft(bar, id) }
        }
        bar.panel.contentView = container
        bar.panel.isMovable = false
        bar.panel.isMovableByWindowBackground = false
        bar.panel.ignoresMouseEvents = false      // said explicitly, or clicks fall through the transparent strip
        bar.panel.setFrame(geometry.panel, display: true)
        bar.panel.orderFrontRegardless()
        let edgeView = EdgeView()
        edgeView.onRest = { [weak self, weak bar] in if let bar { self?.slide(bar, away: false); self?.pointerLeft(bar, id) } }
        bar.edge.contentView = edgeView
        bar.edge.ignoresMouseEvents = false
        return bar
    }

    // MARK: Full screen

    private func isFullScreen(_ id: CGDirectDisplayID) -> Bool {
        let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
        for display in PrivateCalls.displayDesktops() ?? [] {
            let name = display["Display Identifier"] as? String
            guard name == uuid || (name == "Main" && id == CGMainDisplayID()), let space = display["Current Space"] as? [String: Any] else { continue }
            return space["type"] as? Int == 4
        }
        return NSApp.currentSystemPresentationOptions.contains(.fullScreen)
    }

    private func checkFullScreen() {
        var any = false
        for (id, bar) in bars {
            let full = isFullScreen(id)
            any = any || full
            if full { bar.edge.orderFrontRegardless() } else { bar.edge.orderOut(nil) }
            if full != bar.isAway { slide(bar, away: full) }
        }
        app.bars.wantTopBar(any && !app.settings.value.guardInFullScreen, for: "full screen")
    }

    private func slide(_ bar: Bar, away: Bool) {
        bar.leaving?.cancel()
        bar.isAway = away
        let shown = bar.container.geometry.panel, hidden = shown.offsetBy(dx: 0, dy: -shown.height)
        bar.panel.ignoresMouseEvents = away
        if away { DockLens.shared.stop(); HoverLabel.shared.hide() }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if still { bar.panel.setFrame(shown, display: true) }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = still ? 0.15 : 0.2
            bar.panel.animator().alphaValue = away ? 0 : 1
            if !still { bar.panel.animator().setFrame(away ? hidden : shown, display: true) }
        }
    }

    private func pointerLeft(_ bar: Bar, _ id: CGDirectDisplayID) {
        guard !bar.isAway, isFullScreen(id) else { return }
        bar.leaving?.cancel()
        bar.leaving = Task { [weak self, weak bar] in
            repeat { try? await Task.sleep(for: .milliseconds(600)) } while !Task.isCancelled && (BarLock.shared.isLocked || ItemRegistry.shared.focused != nil)
            guard !Task.isCancelled, let self, let bar, !bar.panel.frame.contains(NSEvent.mouseLocation), isFullScreen(id) else { return }
            slide(bar, away: true)
        }
    }

    // MARK: Keyboard

    private var mainBar: Bar? {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return screen.flatMap(Self.id).flatMap { bars[$0] } ?? bars.values.first
    }

    /// Opens an item by its name on the display in use, for the keyboard shortcuts.
    func press(_ name: String) {
        guard let bar = mainBar, let id = bars.first(where: { $0.value === bar })?.key else { return }
        let wasAway = bar.isAway
        if wasAway { slide(bar, away: false) }
        Task {
            if wasAway { try? await Task.sleep(for: .milliseconds(250)) }       // the popover needs the bar in its place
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
            pointerLeft(bar, id)
        }
    }

    /// Moves the keyboard to the bar: arrows and Tab move, Return or Up opens, Escape goes back.
    func focusKeyboard() {
        guard let bar = mainBar else { return }
        let registry = ItemRegistry.shared
        guard let first = registry.ordered(on: bar.panel).first else { return }
        if bar.isAway { slide(bar, away: false) }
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
        if let id = bars.first(where: { $0.value === bar })?.key { pointerLeft(bar, id) }
    }
}
