import AppKit

/// The window that holds the bar on one display. Clicking it never takes the focus away from the user's app.
final class BarPanel: NSPanel {
    /// Gets key presses first while the keyboard is on the bar. Returns true when it used the key.
    var keyHandler: ((NSEvent) -> Bool)?
    /// Set on a popover that fades out: the user's app has the keyboard back already.
    var refusesKeyboard = false
    /// The bar has slid out of its window. The window stays where it is, so everything that opens above the bar finds its place at once.
    var isTucked = false { didSet { ignoresMouseEvents = isTucked } }
    /// Called when the keyboard goes to another window.
    var lostKeyboard: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true        // first, because this also sets the level
        // Just above the Dock (20). Below notifications (23) and the top bar (24), so it never covers system messages.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .canJoinAllApplications, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        allowsToolTipsWhenApplicationIsInactive = true      // UniBar is never the active app
    }

    override var canBecomeKey: Bool { !refusesKeyboard }       // search fields need the keyboard
    override var canBecomeMain: Bool { false }

    override func resignKey() {
        super.resignKey()
        lostKeyboard?()
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, keyHandler?(event) == true { return }
        // On a Mac, a Control-click is a right click, also on an empty part of the bar.
        if event.type == .leftMouseDown, event.modifierFlags.contains(.control), let bar = contentView as? BarContainerView {
            bar.hitTest(event.locationInWindow)?.rightMouseDown(with: event)
            return
        }
        super.sendEvent(event)
    }
}
