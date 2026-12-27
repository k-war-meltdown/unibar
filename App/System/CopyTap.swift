import AppKit
import UniBarCore

/// One copy on the screen and the real window behind it.
struct CopyTarget: Sendable {
    var map: CopyMap
    var pid: pid_t
    var window: CGWindowID
    /// The corner of the real window, with its invisible border.
    var origin: CGPoint
}

/// Hands clicks on a live copy to the real window. The click itself is taken out, because the app would
/// otherwise see a click outside its window and close it. Runs on its own thread, and only while a copy shows.
final class CopyTap: @unchecked Sendable {       // every stored value is protected by `lock`
    private let lock = NSLock()
    private var targets: [CopyTarget] = []
    private var pressed: CopyTarget?
    private var swallowsUp = false
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private let clickedHidden: @Sendable (CopyTarget) -> Void

    /// `clickedHidden` is called for a click on the real window, which the user cannot see.
    init(clickedHidden: @escaping @Sendable (CopyTarget) -> Void) { self.clickedHidden = clickedHidden }

    /// The last target lies on top.
    func update(_ new: [CopyTarget]) { lock.withLock { targets = new } }

    func start() -> Bool {
        guard lock.withLock({ port == nil }) else { return true }
        let kinds: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .leftMouseDragged, .mouseMoved, .scrollWheel]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let isTaken = autoreleasepool { Unmanaged<CopyTap>.fromOpaque(info).takeUnretainedValue().handle(type, event) }
            return isTaken ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                           callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        lock.withLock { self.port = port }
        let thread = Thread { [self] in          // keeps the tap alive until `stop`
            let source = lock.withLock { self.port.flatMap { CFMachPortCreateRunLoopSource(nil, $0, 0) } }
            guard let source else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            lock.withLock { loop = CFRunLoopGetCurrent() }
            CFRunLoopRun()
        }
        thread.name = "app.unibar.copy-clicks"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        lock.withLock {
            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            if let loop { CFRunLoopStop(loop) }
            port = nil
            loop = nil
            targets = []
            pressed = nil
        }
    }

    /// Returns true when the event must not reach anyone else.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.withLock { if let port { CGEvent.tapEnable(tap: port, enable: true) } }
            return false
        }
        let isDown = type == .leftMouseDown || type == .rightMouseDown, isUp = type == .leftMouseUp || type == .rightMouseUp
        let (all, held) = lock.withLock { (targets, pressed) }
        var point = event.location
        if let held {                                    // a slider may be dragged past the edge
            let copy = held.map.copy
            point = CGPoint(x: min(max(point.x, copy.minX), copy.maxX - 1), y: min(max(point.y, copy.minY), copy.maxY - 1))
        }
        guard let target = held ?? all.last(where: { $0.map.copy.contains(point) }), let real = target.map.realPoint(point) else {
            return hiddenClick(point, all, isDown: isDown, isUp: isUp)
        }
        if isDown { lock.withLock { pressed = target } }
        if isUp { lock.withLock { pressed = nil } }
        guard let twin = event.copy() else { return false }
        twin.location = real
        for field in [51, 91, 92] {                      // the window the event is for
            if let field = CGEventField(rawValue: UInt32(field)) { twin.setIntegerValueField(field, value: Int64(target.window)) }
        }
        PrivateCalls.setWindowPlace(twin, CGPoint(x: real.x - target.origin.x, y: real.y - target.origin.y))
        twin.postToPid(target.pid)
        // Movements still have to move the pointer, so only clicks and scrolling are taken out.
        return isDown || isUp || type == .scrollWheel
    }

    /// Nobody should press a button they cannot see. A click there closes the window instead.
    private func hiddenClick(_ point: CGPoint, _ all: [CopyTarget], isDown: Bool, isUp: Bool) -> Bool {
        if isUp, lock.withLock({ swallowsUp }) { lock.withLock { swallowsUp = false }; return true }
        guard isDown, let target = all.last(where: { $0.map.real.contains(point) }), Self.topWindow(at: point) == target.window else { return false }
        lock.withLock { swallowsUp = true }
        clickedHidden(target)
        return true
    }

    /// The window a click would reach, without UniBar's own cover. Something else on top, such as a system prompt, is never blocked.
    private static func topWindow(at point: CGPoint) -> CGWindowID? {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list where window[kCGWindowOwnerPID as String] as? pid_t != getpid() {
            guard let box = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: box),
                  frame.contains(point), window[kCGWindowAlpha as String] as? Double ?? 0 > 0,
                  window[kCGWindowLayer as String] as? Int ?? 0 < Int(CGWindowLevelForKey(.cursorWindow)) else { continue }
            return window[kCGWindowNumber as String] as? CGWindowID
        }
        return nil
    }
}
