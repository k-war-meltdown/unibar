import AppKit
import ApplicationServices
import Observation
import UniBarCore

/// Puts windows into halves, thirds and quarters, and keeps snapped neighbors together.
@MainActor @Observable final class Snapper {
    /// The zone under the pointer while a window is held over the layouts.
    private(set) var highlighted: SnapZone?
    /// The name of another window manager that is running. Two of them would fight, so UniBar steps back.
    private(set) var otherManager: String?
    var problem: String? { otherManager.map { "Snapping is off because \($0) is running." } }

    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let windows: WindowStore
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var observation: NSKeyValueObservation?
    @ObservationIgnored private var snapped: [CGWindowID: Snapped] = [:]
    @ObservationIgnored private var settling: [CGWindowID: Task<Void, Never>] = [:]
    @ObservationIgnored private var quietUntil: [CGWindowID: Date] = [:]
    @ObservationIgnored private var drag: Drag?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var isShowing = false

    private struct Snapped {
        let node: AXNode
        var zone: SnapZone
        var frame: CGRect
        /// Where the window was before it was snapped.
        let original: CGRect
    }
    private struct Drag { let id: CGWindowID; let node: AXNode; let start: CGRect; var frame: CGRect }

    static let gap: CGFloat = 8
    private static let popover = "snap-layouts"
    private static let managers: Set<String> = ["rectangle", "rectangle pro", "magnet", "aerospace", "amethyst", "moom", "bettersnaptool",
                                                "swish", "yabai", "divvy", "spectacle", "hookshot"]

    init(settings: SettingsStore, windows: WindowStore) {
        self.settings = settings
        self.windows = windows
    }

    var isOn: Bool { settings.value.snapping && otherManager == nil }

    func start() {
        isRunning = true
        if observation == nil {
            observation = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
                Task { @MainActor in self?.findManagers() }
            }
        }
        findManagers()
        guard !isListening else { return }
        isListening = true
        windows.onEvent { [weak self] event in self?.handle(event) }
    }

    func stop() {
        isRunning = false
        observation = nil
        endDrag(snap: false)
        settling.values.forEach { $0.cancel() }
        settling = [:]
        quietUntil = [:]
    }

    private func findManagers() {
        let name = NSWorkspace.shared.runningApplications.compactMap(\.localizedName).first { Self.managers.contains($0.lowercased()) }
        if name != otherManager { otherManager = name }
    }

    // MARK: Snapping

    func snap(_ w: WindowInfo, to zone: SnapZone) {
        guard isOn else { return }
        Task { await place(w.node, w.id, zone) }
    }

    /// Pressing left or right again goes on to the third on that side, and back.
    func snapFocused(_ zone: SnapZone) {
        guard isOn, let window = focused else { NSSound.beep(); return }
        var zone = zone
        if zone == .left, snapped[window.id]?.zone == .left { zone = .leftThird }
        if zone == .right, snapped[window.id]?.zone == .right { zone = .rightThird }
        snap(window, to: zone)
    }

    func undo() {
        guard let window = focused, let old = snapped[window.id] else { NSSound.beep(); return }
        forget(window.id)
        quietUntil[window.id] = Date.now.addingTimeInterval(1)
        Task { await AXClient.shared.setFrame(old.node, old.original) }
    }

    /// Puts a window into its place for a line in the launcher. Returns where it was, or nil when it did not move.
    func arrange(_ window: WindowInfo, to zone: SnapZone) async -> CGRect? {
        guard isOn, let before = await AXClient.shared.frame(window.node) else { return nil }
        await place(window.node, window.id, zone)
        return snapped[window.id]?.zone == zone ? before : nil
    }

    func putBack(_ window: WindowInfo, to frame: CGRect) async {
        forget(window.id)
        quietUntil[window.id] = Date.now.addingTimeInterval(1)
        await AXClient.shared.setFrame(window.node, frame)
    }

    private var focused: WindowInfo? {
        let active = windows.activeID
        return windows.windows.first { $0.id == active }
    }

    private func place(_ node: AXNode, _ id: CGWindowID, _ zone: SnapZone, original: CGRect? = nil, on screen: NSScreen? = nil) async {
        let client = AXClient.shared
        guard let live = await client.window(node), !live.isFullScreen, !live.isMinimized,
              await client.canSet(node, kAXPositionAttribute), let screen = screen ?? Self.screen(of: live.frame) else { NSSound.beep(); return }
        settling.removeValue(forKey: id)?.cancel()
        quietUntil[id] = Date.now.addingTimeInterval(1.5)
        let first = snapped[id]?.original ?? original ?? live.frame
        let target = zone.frame(in: area(of: screen), gap: Self.gap, current: live.frame.size)
        snapped[id] = Snapped(node: node, zone: zone, frame: target, original: first)
        await client.setFrame(node, target)
        if let real = await client.frame(node) { snapped[id]?.frame = real }
        quietUntil[id] = Date.now.addingTimeInterval(0.5)
    }

    /// The display above the bar, without the top bar or a Dock at the side. The origin is top left.
    private func area(of screen: NSScreen) -> CGRect {
        let full = screen.frame, visible = screen.visibleFrame
        let bottom = max(visible.minY, full.minY + Reserved.height(settings.value))
        return Self.flipped(NSRect(x: visible.minX, y: bottom, width: visible.width, height: visible.maxY - bottom))
    }

    private static func flipped(_ rect: NSRect) -> CGRect {
        CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func screen(of frame: CGRect) -> NSScreen? {
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { flipped($0.frame).contains(middle) }
            ?? NSScreen.screens.first { flipped($0.frame).intersects(frame) } ?? NSScreen.main
    }

    // MARK: Changes the user makes

    private func handle(_ event: WindowEvent) {
        guard isRunning else { return }
        switch event {
        case .created, .renamed: break
        case .moved(let window):
            changed(window)
            startDrag(window)
        case .resized(let window): changed(window)
        case .closed(let id):
            forget(id)
            quietUntil[id] = nil
            if drag?.id == id { endDrag(snap: false) }
        }
    }

    private func isQuiet(_ id: CGWindowID) -> Bool { quietUntil[id].map { $0 > .now } ?? false }

    private func changed(_ window: WindowInfo) {
        if drag?.id == window.id {
            drag?.frame = window.frame
            pointerMoved()
        }
        let id = window.id
        guard snapped[id] != nil, !isQuiet(id) else { return }
        settling[id]?.cancel()
        settling[id] = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            } while NSEvent.pressedMouseButtons != 0
            await self?.settle(id)
        }
    }

    /// The button is up: a moved window leaves its place, and a resized one takes its neighbors along.
    private func settle(_ id: CGWindowID) async {
        let client = AXClient.shared
        guard isOn, let old = snapped[id], let live = await client.window(old.node), !Task.isCancelled else { return }
        let new = live.frame
        if live.isFullScreen || live.isMinimized { forget(id); return }
        let sameSize = abs(new.width - old.frame.width) <= 2 && abs(new.height - old.frame.height) <= 2
        if sameSize {
            if abs(new.minX - old.frame.minX) > 2 || abs(new.minY - old.frame.minY) > 2 { forget(id) }
            return
        }
        snapped[id]?.frame = new
        let open = Set(windows.windows.filter { !$0.isMinimized }.map(\.id))
        for (other, neighbor) in snapped where other != id && open.contains(other) {
            guard let frame = SharedEdge.follow(neighbor: neighbor.frame, old: old.frame, new: new, gap: Self.gap) else { continue }
            quietUntil[other] = Date.now.addingTimeInterval(1.5)
            await client.setFrame(neighbor.node, frame)
            let real = await client.frame(neighbor.node)
            snapped[other]?.frame = real ?? frame
            quietUntil[other] = Date.now.addingTimeInterval(0.5)
        }
    }

    private func forget(_ id: CGWindowID) {
        snapped[id] = nil
        settling.removeValue(forKey: id)?.cancel()
    }

    // MARK: Dragging a window onto the bar

    private func startDrag(_ window: WindowInfo) {
        guard drag == nil, isOn, NSEvent.pressedMouseButtons & 1 != 0, window.isStandard, !window.isFullScreen, !isQuiet(window.id) else { return }
        drag = Drag(id: window.id, node: window.node, start: windows.frameBefore[window.id] ?? window.frame, frame: window.frame)
        // Exists only while a window is moving, so nothing runs when the pointer is used for other things.
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let isUp = event.type == .leftMouseUp
            MainActor.assumeIsolated { if isUp { self?.pointerMoved(); self?.endDrag(snap: true) } else { self?.pointerMoved() } }
        }
        pointerMoved()
    }

    private func pointerMoved() {
        guard let drag else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) else { return }
        let isOverBar = mouse.y <= screen.frame.minY + Reserved.bar(settings.value)
        if isShowing {
            let frame = PopoverCenter.shared.frame
            guard PopoverCenter.shared.openID == Self.popover, isOverBar || frame.insetBy(dx: -40, dy: -40).contains(mouse) else {
                hideLayouts()
                return
            }
            let zone = SnapLayout.zone(at: CGPoint(x: mouse.x - frame.minX - SnapLayout.padding, y: frame.maxY - mouse.y - SnapLayout.padding))
            if zone != highlighted { highlighted = zone }
        } else if isOverBar {
            // The pointer holds a moving window near its top. Further down, the user is resizing it.
            let pointer = (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y
            guard pointer - drag.frame.minY < 90, let anchor = self.anchor(on: screen, near: mouse.x) else { return }
            isShowing = true
            PopoverCenter.shared.show(Self.popover, from: anchor) { SnapView(snapper: self) }
        }
    }

    /// A hidden bar has come in below a window that is held still.
    func barShown() { pointerMoved() }

    /// The button of the bar closest to the pointer. A hidden bar has none, so the layouts wait until it shows.
    private func anchor(on screen: NSScreen, near x: CGFloat) -> Anchor? {
        ItemRegistry.shared.entries.values.map(\.anchor)
            .filter { $0.screen == screen && $0.view?.window?.frame.minY == screen.frame.minY && ($0.view?.window as? BarPanel)?.isTucked != true }
            .min { abs($0.frame.midX - x) < abs($1.frame.midX - x) }
    }

    private func hideLayouts() {
        isShowing = false
        highlighted = nil
        if PopoverCenter.shared.openID == Self.popover { PopoverCenter.shared.close() }
    }

    private func endDrag(snap: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let ended = drag else { return }
        let mouse = NSEvent.mouseLocation, zone = isShowing ? highlighted : nil
        drag = nil
        hideLayouts()
        guard snap, let zone else { return }
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        settling.removeValue(forKey: ended.id)?.cancel()
        Task {
            try? await Task.sleep(for: .milliseconds(100))        // the app first finishes its own move
            await place(ended.node, ended.id, zone, original: ended.start, on: screen)
        }
    }
}
