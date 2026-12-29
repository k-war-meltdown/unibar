import AppKit
import ApplicationServices
import Observation
import UniBarCore

/// The space at the bottom of every display that belongs to the bar.
enum Reserved {
    /// What windows have to leave free. A bar that hides itself needs nothing.
    static func height(_ settings: UniBarSettings) -> CGFloat { settings.autoHide ? 0 : bar(settings) }
    /// Where the bar is while it shows.
    static func bar(_ settings: UniBarSettings) -> CGFloat {
        BarGeometry(display: .zero, height: Metrics(size: settings.size).barHeight,
                    sideMargin: settings.edgeToEdge ? 0 : CGFloat(settings.sideMargin),
                    bottomMargin: settings.edgeToEdge ? 0 : CGFloat(settings.bottomMargin)).reserved
    }
}

/// `CGDisplayBounds` of every display. The origin is top left, as in Accessibility.
enum DisplayBounds {
    static var all: [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        CGGetActiveDisplayList(UInt32(ids.count), &ids, &count)
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// Moves windows out from behind the bar, after the user has let go of them. It never argues with an app.
@MainActor @Observable final class WindowKeeper {
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private let windows: WindowStore
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var isListening = false
    @ObservationIgnored private var pending: [CGWindowID: Task<Void, Never>] = [:]
    @ObservationIgnored private var stubborn: Set<CGWindowID> = []
    @ObservationIgnored private var quietUntil: [CGWindowID: Date] = [:]

    init(settings: SettingsStore, windows: WindowStore) {
        self.settings = settings
        self.windows = windows
    }

    func start() {
        isRunning = true
        guard !isListening else { return }
        isListening = true
        windows.onEvent { [weak self] event in self?.handle(event) }
    }

    func stop() {
        isRunning = false
        pending.values.forEach { $0.cancel() }
        pending = [:]
        quietUntil = [:]
    }

    private func handle(_ event: WindowEvent) {
        guard isRunning else { return }
        switch event {
        case .created(let window), .moved(let window), .resized(let window): check(window)
        case .renamed: break
        case .closed(let id):
            pending.removeValue(forKey: id)?.cancel()
            stubborn.remove(id)
            quietUntil[id] = nil
        }
    }

    /// The bar stays again after it has been hiding, so the windows that used its place make room.
    func checkAll() { if isRunning { windows.windows.forEach(check) } }

    private func check(_ window: WindowInfo) {
        let id = window.id, node = window.node, pid = window.pid
        guard settings.value.keepsWindowsClear, window.isStandard, !window.isFullScreen, !window.isMinimized, pid != getpid(),
              !stubborn.contains(id), quietUntil[id].map({ $0 < .now }) ?? true, !isSkipped(pid) else { return }
        pending[id]?.cancel()
        pending[id] = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            } while NSEvent.pressedMouseButtons != 0
            await self?.correct(node, id)
            if !Task.isCancelled { self?.pending[id] = nil }
        }
    }

    private func isSkipped(_ pid: pid_t) -> Bool {
        guard !settings.value.keepClearSkips.isEmpty, let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier else { return false }
        return settings.value.keepClearSkips.contains(id)
    }

    private func correct(_ node: AXNode, _ id: CGWindowID) async {
        let client = AXClient.shared
        guard let live = await client.window(node), live.isStandard, !live.isFullScreen, !live.isMinimized,
              let (target, limit) = fixed(live.frame), await client.canSet(node, kAXSizeAttribute), !Task.isCancelled else { return }
        quietUntil[id] = Date.now.addingTimeInterval(1)          // until the correction is finished
        await client.setFrame(node, target)
        quietUntil[id] = Date.now.addingTimeInterval(0.5)
        try? await Task.sleep(for: .milliseconds(300))
        guard !Task.isCancelled, NSEvent.pressedMouseButtons == 0, let result = await client.frame(node) else { return }
        // Some apps insist on their own size. Leave those windows alone from now on.
        if result.maxY > limit + 4 { stubborn.insert(id) }
    }

    /// The corrected frame and the top of the bar on that display, or nil when the window is fine.
    private func fixed(_ frame: CGRect) -> (CGRect, CGFloat)? {
        let height = Reserved.height(settings.value)
        for display in DisplayBounds.all {
            let top = display.maxY - height
            if let target = Clearance.fixed(window: frame, display: display, barTop: top) { return (target, top) }
        }
        return nil
    }
}
