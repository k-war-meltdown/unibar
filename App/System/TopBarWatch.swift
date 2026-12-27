import AppKit
import UniBarCore

/// Keeps macOS's menu bar out of sight in every app while the pointer guard runs. An app that does not take on "hide the menu bar" makes
/// macOS hold the bar out, and no other app can change that. So the bar is made invisible as long as `TopBarKeeper` says so.
@MainActor final class TopBarWatch {
    static let shared = TopBarWatch()
    private var keeper = TopBarKeeper()
    private var loop: Task<Void, Never>?
    private var front: NSKeyValueObservation?
    private var space: NSObjectProtocol?
    private var frontPID: pid_t?
    /// What hung from the top before the bar was called, such as an overlay that is always there.
    private var before: Set<CGWindowID> = []

    private var now: Double { ProcessInfo.processInfo.systemUptime }
    /// Who lets the menu bar show all the time in macOS sees it in every app, as macOS has it.
    private var userHidesBar: Bool {
        let macOS = UserDefaults.standard
        guard macOS.bool(forKey: "_HIHideMenuBar") else { return false }
        return !macOS.bool(forKey: "AppleMenuBarVisibleInFullscreen") || !Self.isFullScreen
    }
    private static var isFullScreen: Bool {
        (PrivateCalls.displayDesktops() ?? []).contains { ($0["Current Space"] as? [String: Any])?["type"] as? Int == 4 }
    }

    func start() {
        guard front == nil else { return }
        frontPID = NSWorkspace.shared.menuBarOwningApplication?.processIdentifier
        before = []
        keeper.start(now: now, look())
        front = NSWorkspace.shared.observe(\.menuBarOwningApplication) { [weak self] _, _ in
            if Thread.isMainThread { MainActor.assumeIsolated { self?.appChanged() } } else { Task { @MainActor in self?.appChanged() } }
        }
        space = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
            [weak self] _ in MainActor.assumeIsolated { self?.desktopChanged() }
        }
        follow()
    }

    func stop() {
        loop?.cancel()
        front?.invalidate()
        if let space { NSWorkspace.shared.notificationCenter.removeObserver(space) }
        (loop, front, space, frontPID) = (nil, nil, nil, nil)
        TopBarHider.shared.isHeldOut = false
    }

    func edgeTouched() {
        guard front != nil else { return }
        before = Self.hanging(Self.windows())
        keeper.edgeTouched()
        follow()
    }

    private func appChanged() {
        guard front != nil, let app = NSWorkspace.shared.menuBarOwningApplication, app.processIdentifier != frontPID else { return }
        frontPID = app.processIdentifier
        keeper.appChanged(now: now, isNew: !app.isFinishedLaunching || app.launchDate.map { $0.timeIntervalSinceNow > -20 } ?? false)
        follow()
    }

    private func desktopChanged() {
        guard front != nil else { return }
        keeper.desktopChanged(now: now)
        follow()
    }

    /// Looks five times a second while there is something to decide, and otherwise every two seconds.
    private func follow() {
        loop?.cancel()
        apply()
        loop = Task { [weak self] in
            while let self {
                let canRest = !userHidesBar || CGDisplayIsAsleep(CGMainDisplayID()) != 0
                try? await Task.sleep(for: keeper.needsQuickLooks && !canRest ? .milliseconds(200) : .seconds(2), tolerance: .milliseconds(50))
                if Task.isCancelled { return }
                if !canRest { keeper.step(now: now, look()) }
                apply()
            }
        }
    }

    private func apply() { TopBarHider.shared.isHeldOut = keeper.isHiding && userHidesBar }      // each time, because macOS clears it now and then

    // MARK: Looking

    private struct Window { let id: CGWindowID, owner: pid_t, ownerName: String, level: Int, frame: CGRect }

    private static func windows() -> [Window] {
        (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { window in
            guard let level = window[kCGWindowLayer as String] as? Int, level > 0, let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let owner = window[kCGWindowOwnerPID as String] as? pid_t, let box = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box) else { return nil }
            return Window(id: id, owner: owner, ownerName: window[kCGWindowOwnerName as String] as? String ?? "", level: level, frame: frame)
        }
    }

    private static func hanging(_ windows: [Window]) -> Set<CGWindowID> {
        let displays = NativeBarController.pointerRules.displays, me = ProcessInfo.processInfo.processIdentifier
        return Set(windows.filter { window in
            window.owner != me && window.ownerName != "Window Server"
                && displays.contains { $0.intersects(window.frame) && PanelRule.hangs(window.frame, display: $0) }
        }.map(\.id))
    }

    private func look() -> TopBarKeeper.Look {
        let windows = Self.windows()
        // Window Server owns the bar itself. It is on the screen only while the bar is out.
        let bars = windows.filter { $0.level == Int(CGWindowLevelForKey(.mainMenuWindow)) && $0.ownerName == "Window Server" }
        let isPointerIn = Self.isPointerInBar(height: bars.map(\.frame.height).max() ?? 30)
        guard !bars.isEmpty else { return .init(pointerIsInBar: isPointerIn) }
        return .init(isOut: true, pointerIsInBar: isPointerIn, panelHangs: !Self.hanging(windows).isSubset(of: before))
    }

    /// A little more than the bar itself, so the way to its lowest points does not end it.
    private static func isPointerInBar(height: CGFloat) -> Bool {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) && $0.frame.maxY - point.y < height + 14 }
    }
}
