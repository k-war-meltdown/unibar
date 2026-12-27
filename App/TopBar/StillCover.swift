import AppKit
import ScreenCaptureKit
import UniBarCore

/// A picture of what is on the screen now, laid over the spot where an app is about to open its tray window.
/// The window opens underneath, moves down, and only then the picture goes away. Clicks pass through it.
@MainActor final class StillCover {
    private let panel = BarPanel()
    private let picture = NSView()
    private let area: CGRect
    private var isLifted = false

    /// `area` has its origin at the top left of the main display.
    init(_ image: CGImage, area: CGRect) {
        self.area = area
        let content = NSView(frame: NSRect(origin: .zero, size: area.size))
        content.wantsLayer = true
        content.layer?.masksToBounds = true
        picture.frame = content.bounds
        picture.wantsLayer = true
        picture.layer?.contentsGravity = .resize
        picture.layer?.contents = image
        content.addSubview(picture)
        panel.contentView = content
        panel.level = NSWindow.Level(rawValue: LiveCopy.coverLevel(above: 101))
        panel.ignoresMouseEvents = true
        panel.setFrame(LivePicture.flipped(area), display: true)
        panel.orderFrontRegardless()
        CATransaction.flush()
    }

    /// Some apps open their window on an unusually high level.
    func rise(above layer: Int) {
        let level = LiveCopy.coverLevel(above: layer)
        if panel.level.rawValue < level { panel.level = NSWindow.Level(rawValue: level) }
    }

    /// Frees everything below this height, so the cover never hides the window in its new place.
    func trim(above y: CGFloat) {
        let height = min(max(y - area.minY, 0), area.height)
        guard !isLifted, height < panel.frame.height else { return }
        let frame = CGRect(x: area.minX, y: area.minY, width: area.width, height: height)
        panel.setFrame(LivePicture.flipped(frame), display: false)
        picture.frame.origin.y = height - area.height
    }

    func lift() {
        guard !isLifted else { return }
        isLifted = true
        let panel = panel
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil); panel.contentView = nil } })
    }
}

/// Takes the picture for a cover, at the moment of the click.
@MainActor final class CoverCamera {
    static let shared = CoverCamera()
    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    private struct Shot { let area: CGRect; let image: CGImage; let at: Date }
    private var last: Shot?
    private var taking: Task<Void, Never>?
    private var resting: Task<Void, Never>?
    private var filters: [CGDirectDisplayID: SCContentFilter] = [:]
    private var watch: NSObjectProtocol?

    private init() {
        watch = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.filters = [:]; self?.last = nil; self?.warmUp() }
        }
    }

    /// The first picture of a display needs a slow preparation. Done early, not even the first click after the start has to wait for it.
    func warmUp() {
        guard Self.isAllowed else { return }
        Task { for id in NSScreen.screens.compactMap(PanelController.id) { _ = await filter(for: id) } }
    }

    /// The pointer is on an icon whose window opens in this area. Only the slow preparation is done here and no picture is taken:
    /// macOS answers every picture with a recording mark, and in a full top bar that can push out the app-control mark.
    func getReady(_ area: CGRect) {
        guard Self.isAllowed, let id = Self.display(of: area) else { return }
        resting?.cancel()
        resting = Task { _ = await filter(for: id) }
    }

    private static func display(of area: CGRect) -> CGDirectDisplayID? {
        let middle = CGPoint(x: area.midX, y: area.midY)
        return NSScreen.screens.first { LivePicture.flipped($0.frame).contains(middle) }.flatMap(PanelController.id)
    }

    /// Covers the area now. Waits half a second at most. Usually the picture is there much sooner.
    func cover(_ area: CGRect) async -> StillCover? {
        guard Self.isAllowed else { return nil }
        resting?.cancel()
        if !isFresh(area) { take(area) }
        for _ in 0..<100 where !isFresh(area) { try? await Task.sleep(for: .milliseconds(5)) }
        guard let shot = last, isFresh(area) else { return nil }
        last = nil
        let cover = StillCover(shot.image, area: shot.area)
        try? await Task.sleep(for: .milliseconds(17))       // until it is really on the screen
        return cover
    }

    /// Forgets the picture when the pointer has left, so nothing stays in memory.
    func rest() {
        resting?.cancel()
        last = nil
    }

    private func isFresh(_ area: CGRect) -> Bool { last.map { $0.area == area && $0.at.timeIntervalSinceNow > -1.2 } ?? false }

    private func take(_ area: CGRect) {
        taking?.cancel()
        taking = Task {
            guard let image = await photograph(area), !Task.isCancelled else { return }
            last = Shot(area: area, image: image, at: .now)
        }
    }

    private func photograph(_ area: CGRect) async -> CGImage? {
        let middle = CGPoint(x: area.midX, y: area.midY)
        guard let screen = NSScreen.screens.first(where: { LivePicture.flipped($0.frame).contains(middle) }), let id = PanelController.id(of: screen),
              let known = await filter(for: id) else { return nil }
        let frame = LivePicture.flipped(screen.frame), scale = screen.backingScaleFactor
        let setup = SCStreamConfiguration()
        setup.width = Int(area.width * scale)
        setup.height = Int(area.height * scale)
        setup.sourceRect = area.offsetBy(dx: -frame.minX, dy: -frame.minY)
        setup.showsCursor = false
        nonisolated(unsafe) let filter = known
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
    }

    /// The display without UniBar itself. Making one takes longer than the picture, so it is kept.
    private func filter(for id: CGDirectDisplayID) async -> SCContentFilter? {
        if let known = filters[id] { return known }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let display = content.displays.first(where: { $0.displayID == id }) else { return nil }
        let own = content.applications.filter { $0.processID == getpid() }
        let new = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        if !own.isEmpty { filters[id] = new }          // right after the start macOS may not list UniBar yet
        return new
    }
}
