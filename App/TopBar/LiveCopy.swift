import AppKit
import ScreenCaptureKit
import SwiftUI
import UniBarCore

/// For apps that do not let their tray window be moved: a live copy of it above UniBar that works like the real one,
/// and a cover over the real one that shows what is behind it. The same for every app and for every window it opens.
/// macOS shows its purple dot while this runs.
@MainActor final class LiveCopy {
    static let shared = LiveCopy()
    /// For the test report.
    private(set) var status = "never used"

    /// The whole window, the part of it that can be seen, and where the copy of that part goes.
    struct Frames { var window: CGRect; var real: CGRect; var place: CGRect }

    private struct Copy {
        let pid: pid_t
        /// The whole window, and the part of it that can be seen and is copied.
        var window: CGRect
        var real: CGRect
        var place: CGRect
        let picture: LivePicture
        let cover: LivePicture
        var covered: CGRect
        let display: CGRect
        let scale: CGFloat
    }
    private var copies: [CGWindowID: Copy] = [:]
    private var order: [CGWindowID] = []
    private var tap: CopyTap?
    private var failed: Set<CGWindowID> = []
    private var hasExplained = false          // once for each start of UniBar

    static var isAllowed: Bool { CGPreflightScreenCaptureAccess() }

    // MARK: While the window is open

    /// Call again whenever the real window has a new place or size. `real` and `place` have their origin at the top left.
    func show(_ id: CGWindowID, pid: pid_t, layer: Int, at frames: Frames, anchor: Anchor) {
        let (window, real) = (frames.window, frames.real)
        guard Self.isAllowed else { status = "no permission"; explain(anchor); return }
        guard !failed.contains(id), let (display, scale) = Self.display(of: real) else { return }
        // Menus and other second windows stay next to the first one.
        let first = order.prefix { $0 != id }.first { copies[$0]?.pid == pid }.flatMap { copies[$0] }
        let place = first.map { CopyPlace.child(real: real, parentReal: $0.real, parentCopy: $0.place, display: Self.screenFrame(of: $0.place)) } ?? frames.place
        if copies[id] != nil { change(id, window: window, real: real, place: place); return }

        let area = CopyPlace.cover(for: real, display: display)
        let cover = LivePicture(frame: area, level: Self.coverLevel(above: layer), corner: 0, fades: false)
        // Above every cover, because a tall window's copy can reach up to its own cover.
        let level = Self.coverLevel(above: max(layer, 101)) + 20 + order.count
        let picture = LivePicture(frame: place, level: level, corner: real == window ? 12 : 0, fades: true)
        copies[id] = Copy(pid: pid, window: window, real: real, place: place, picture: picture, cover: cover, covered: area, display: display, scale: scale)
        order.append(id)
        updateTap()
        status = "starting"
        Task {
            // Starting a live picture takes a quarter of a second. A single one is there at once.
            guard let whole = await WindowCamera.picture(of: id, sharp: true, urgent: true), copies[id]?.picture === picture else { return }
            let scale = CGFloat(whole.width) / window.width
            let part = CGRect(x: (real.minX - window.minX) * scale, y: (real.minY - window.minY) * scale, width: real.width * scale, height: real.height * scale)
            if let cut = whole.cropping(to: part.integral), WindowPreview.showsSomething(cut) { picture.show(cut) }
        }
        Task {
            await startCover(cover, area, pid: pid, scale: scale)
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                guard copies[id]?.picture === picture else { return }
                guard let source = content.windows.first(where: { $0.windowID == id }) else { status = "window not found"; giveUp(id); return }
                let part = real == window ? nil : real.offsetBy(dx: -window.minX, dy: -window.minY)
                try await picture.start(SCContentFilter(desktopIndependentWindow: source), size: real.size, part: part, scale: scale)
                await picture.waitUntilShown(limit: 1000)
                guard copies[id]?.picture === picture else { return }
                status = picture.isLive ? "showing" : "no picture"
                if !picture.isLive { giveUp(id) }
            } catch {
                guard copies[id]?.picture === picture else { return }
                status = "failed: \(error.localizedDescription)"
                giveUp(id)
            }
        }
    }

    var isActive: Bool { !copies.isEmpty }
    /// `point` in screen coordinates.
    func contains(_ point: NSPoint) -> Bool { copies.values.contains { LivePicture.flipped($0.place).contains(point) } }

    /// Takes the copies away while the covers stay until the real windows have closed.
    func fold(pid: pid_t) {
        for copy in copies.values where copy.pid == pid { copy.picture.stop() }
        tap?.update([])
    }

    /// True when the live cover is on the screen, or when there will not be one.
    func isReady(_ id: CGWindowID) -> Bool { failed.contains(id) || !Self.isAllowed || copies[id]?.cover.hasPicture == true }

    /// Takes away the copies of windows that have closed.
    func keep(only open: Set<CGWindowID>, pid: pid_t) {
        for id in order where copies[id]?.pid == pid && !open.contains(id) { close(id) }
    }

    func stop(pid: pid_t) {
        failed = []
        for id in order where copies[id]?.pid == pid { close(id) }
    }

    func stopAll() {
        order.forEach(close)
    }

    // MARK: Parts

    /// Without a working copy the real window has to be visible again. One try for each window is enough.
    private func giveUp(_ id: CGWindowID) {
        failed.insert(id)
        close(id)
    }

    private func close(_ id: CGWindowID) {
        guard let copy = copies.removeValue(forKey: id) else { return }
        order.removeAll { $0 == id }
        copy.picture.stop()
        copy.cover.stop()
        updateTap()
    }

    private func change(_ id: CGWindowID, window: CGRect, real: CGRect, place: CGRect) {
        guard var copy = copies[id], copy.real != real || copy.place != place else { return }
        let covered = CopyPlace.cover(for: real, display: copy.display)
        if !copy.covered.contains(covered) {
            copy.cover.change(frame: covered, part: covered.offsetBy(dx: -copy.display.minX, dy: -copy.display.minY), scale: copy.scale)
            copy.covered = covered
        }
        copy.picture.change(frame: place, part: real == window ? nil : real.offsetBy(dx: -window.minX, dy: -window.minY), scale: copy.scale)
        copy.window = window
        copy.real = real
        copy.place = place
        copies[id] = copy
        updateTap()
    }

    /// The cover shows the display without this app and without UniBar, so it looks as if nothing were there.
    private func startCover(_ cover: LivePicture, _ area: CGRect, pid: pid_t, scale: CGFloat) async {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: area.midX, y: area.midY)) }) else { cover.stop(); return }
        let hidden = content.applications.filter { $0.processID == pid || $0.processID == getpid() }
        let filter = SCContentFilter(display: display, excludingApplications: hidden, exceptingWindows: [])
        let part = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        do { try await cover.start(filter, size: area.size, part: part, scale: scale) } catch { cover.stop() }
    }

    private func updateTap() {
        let targets = order.compactMap { id in
            copies[id].map { copy in
                CopyTarget(map: CopyMap(copy: copy.place, real: copy.real), pid: copy.pid, window: id, origin: copy.window.origin)
            }
        }
        guard !targets.isEmpty else { tap?.stop(); tap = nil; return }
        if tap == nil {
            let new = CopyTap { [weak self] target in Task { @MainActor in await self?.cancel(target) } }
            guard new.start() else { status = "clicks are not allowed"; order.forEach(giveUp); return }
            tap = new
        }
        tap?.update(targets)
    }

    private func cancel(_ target: CopyTarget) async {
        guard let picture = copies[target.window]?.picture else { return }
        let middle = CGPoint(x: target.map.real.midX, y: target.map.real.midY)
        if let node = await AXClient.shared.panel(at: middle, of: target.pid), copies[target.window]?.picture === picture {
            await AXClient.shared.perform(node, kAXCancelAction)
        }
    }

    /// Above the app's window, but always below the screen saver and the system's own prompts.
    static func coverLevel(above layer: Int) -> Int { min(max(layer, 101) + 1, Int(CGWindowLevelForKey(.screenSaverWindow)) - 1) }

    private static func display(of frame: CGRect) -> (CGRect, CGFloat)? {
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        guard let screen = NSScreen.screens.first(where: { LivePicture.flipped($0.frame).contains(middle) }) else { return nil }
        return (LivePicture.flipped(screen.frame), screen.backingScaleFactor)
    }
    private static func screenFrame(of frame: CGRect) -> CGRect { display(of: frame)?.0 ?? frame }

    private func explain(_ anchor: Anchor) {
        guard !hasExplained else { return }
        hasExplained = true
        PopoverCenter.shared.show("live-copy", from: anchor) {
            PopoverPage(title: "This app keeps its window at the top") {
                PopoverNote("With Screen Recording, UniBar can show it here instead.")
                PopoverButton("Allow…") {
                    PopoverCenter.shared.close()
                    if !CGRequestScreenCaptureAccess() { SettingsPage.screenRecording.open() }
                }
            }
        }
    }
}
