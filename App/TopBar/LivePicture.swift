import AppKit
import ScreenCaptureKit
import UniBarCore

/// Receives the pictures of one stream on its own queue.
final class PictureFeed: NSObject, SCStreamOutput, @unchecked Sendable {
    private let pending = LatestPicture<IOSurface>()
    let show: @MainActor (IOSurface) -> Void
    init(show: @escaping @MainActor (IOSurface) -> Void) { self.show = show }
    func stop() { pending.stop() }

    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let image = buffer.imageBuffer, let surface = CVPixelBufferGetIOSurface(image)?.takeUnretainedValue() else { return }
        let picture = unsafeBitCast(surface, to: IOSurface.self)
        guard pending.offer(picture) else { return }
        Task { @MainActor [weak self] in
            guard let self, let picture = pending.take() else { return }
            show(picture)
        }
    }
}

/// A panel that shows a live picture of a window, or of a part of the display. It never takes clicks itself.
@MainActor final class LivePicture {
    private let panel = BarPanel()
    private let fades: Bool
    private let content = NSView()
    private var stream: SCStream?
    private var feed: PictureFeed?
    private var isStopped = false
    private(set) var hasPicture = false
    private(set) var isLive = false

    /// `frame` has its origin at the top left of the main display.
    init(frame: CGRect, level: Int, corner: CGFloat, fades: Bool) {
        self.fades = fades
        content.wantsLayer = true
        content.layer?.contentsGravity = .resize
        content.layer?.cornerRadius = corner
        content.layer?.masksToBounds = true
        panel.contentView = content
        panel.level = NSWindow.Level(rawValue: level)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.setFrame(Self.flipped(frame), display: false)
    }

    /// `part` is the area of the display to show, measured from the display's own top left. Nil shows the whole window.
    func start(_ filter: SCContentFilter, size: CGSize, part: CGRect?, scale: CGFloat) async throws {
        guard !isStopped else { return }
        let feed = PictureFeed { [weak self] in self?.receive($0) }
        let stream = SCStream(filter: filter, configuration: Self.setup(size, part, scale), delegate: nil)
        try stream.addStreamOutput(feed, type: .screen, sampleHandlerQueue: DispatchQueue(label: "app.unibar.picture", qos: .userInteractive))
        self.feed = feed
        self.stream = stream
        panel.orderFrontRegardless()
        try await stream.startCapture()
        if isStopped { try? await stream.stopCapture() }      // closed while it was starting
    }

    /// Waits for the first picture, but never longer than `limit` milliseconds.
    func waitUntilShown(limit: Int) async {
        for _ in 0..<(limit / 10) where !isLive && !isStopped { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func change(frame: CGRect, part: CGRect?, scale: CGFloat) {
        panel.setFrame(Self.flipped(frame), display: true)
        guard let stream else { return }
        let setup = Self.setup(frame.size, part, scale)
        Task { try? await stream.updateConfiguration(setup) }
    }

    func stop() {
        guard !isStopped else { return }
        isStopped = true
        feed?.stop()
        panel.orderOut(nil)
        content.layer?.contents = nil
        if let stream { Task { try? await stream.stopCapture() } }
        stream = nil
        feed = nil
    }

    /// A first picture, until the live ones come.
    func show(_ still: CGImage) {
        guard !isStopped, !hasPicture else { return }
        panel.orderFrontRegardless()
        put(still)
    }

    private func receive(_ picture: IOSurface) {
        guard !isStopped else { return }
        isLive = true
        put(picture)
    }

    private func put(_ picture: Any) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.layer?.contents = picture
        CATransaction.commit()
        guard !hasPicture else { return }
        hasPicture = true
        // The cover has to be there at once. The copy fades in, so it never shows empty.
        guard fades else { panel.alphaValue = 1; return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.12
            panel.animator().alphaValue = 1
        }
    }

    private static func setup(_ size: CGSize, _ part: CGRect?, _ scale: CGFloat) -> SCStreamConfiguration {
        let setup = SCStreamConfiguration()
        setup.width = max(1, Int(size.width * scale))
        setup.height = max(1, Int(size.height * scale))
        setup.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        setup.pixelFormat = kCVPixelFormatType_32BGRA
        setup.showsCursor = false
        setup.ignoreShadowsSingleWindow = true
        if let part { setup.sourceRect = part }
        return setup
    }

    static func flipped(_ rect: CGRect) -> NSRect {
        NSRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY, width: rect.width, height: rect.height)
    }
}
