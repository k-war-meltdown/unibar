import AppKit

/// The name above the item under the pointer, the same for every button of the bar. There is only one, and it moves along.
@MainActor final class HoverLabel {
    static let shared = HoverLabel()
    static let gap: CGFloat = 6
    private let panel = BarPanel()
    private let field = NSTextField(labelWithString: "")
    private let box = NSView()
    private var ownerID: String?
    private var isShown = false
    private var hiddenAt = Date.distantPast
    private var waiting: Task<Void, Never>?

    private init() {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 9
        glass.contentView = box
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        field.lineBreakMode = .byTruncatingMiddle
        box.addSubview(field)
        panel.contentView = glass
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 2)
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
    }

    /// `point` is the middle of the label's lower edge. The first label waits a little; after that they follow at once.
    /// `isDragging` is for what is said while an icon is dragged. Everything else is quiet then.
    func show(_ text: String, for id: String, at point: NSPoint, after delay: Int = 0, isDragging: Bool = false) {
        guard !text.isEmpty, PopoverCenter.shared.openID == nil, isDragging || !BarLock.shared.isLocked else { hide(); return }
        if ownerID == id, isShown {
            if field.stringValue == text { place(point) } else { present(text, point) }
            return
        }
        if ownerID == id, !isShown, waiting != nil { return }
        ownerID = id
        waiting?.cancel()
        waiting = nil
        if isShown || delay == 0 || hiddenAt.timeIntervalSinceNow > -0.25 { present(text, point); return }
        waiting = Task {
            try? await Task.sleep(for: .milliseconds(delay))
            if !Task.isCancelled, ownerID == id { waiting = nil; present(text, point) }
        }
    }

    /// Without an owner the label goes away whatever it belongs to.
    func hide(_ id: String? = nil) {
        guard id == nil || id == ownerID else { return }
        waiting?.cancel()
        waiting = nil
        ownerID = nil
        guard isShown else { return }
        isShown = false
        hiddenAt = .now
        fade(to: 0)
    }

    private func present(_ text: String, _ point: NSPoint) {
        field.stringValue = text
        let size = field.fittingSize, width = min(ceil(size.width), 360)
        panel.setContentSize(NSSize(width: width + 18, height: 24))
        box.frame = NSRect(x: 0, y: 0, width: width + 18, height: 24)
        field.frame = NSRect(x: 9, y: (24 - size.height) / 2, width: width, height: size.height)
        place(point)
        guard !isShown else { return }
        isShown = true
        panel.orderFrontRegardless()
        fade(to: 1)
    }

    private func place(_ point: NSPoint) {
        let size = panel.frame.size, screen = NSScreen.screens.first { $0.frame.contains(point) }?.frame ?? .infinite
        let x = min(max(point.x - size.width / 2, screen.minX + 6), screen.maxX - 6 - size.width)
        let origin = NSPoint(x: (x * 2).rounded() / 2, y: (point.y * 2).rounded() / 2)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    private func fade(to alpha: CGFloat) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = alpha == 1 ? 0.08 : 0.12
            panel.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { if !self.isShown { self.panel.orderOut(nil) } } })
    }
}
