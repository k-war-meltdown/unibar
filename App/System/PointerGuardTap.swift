import CoreGraphics
import Foundation
import UniBarCore

/// Applies `PointerGuard` to the real pointer. It runs on its own thread, so a busy app never makes the pointer lag.
final class PointerGuardTap: @unchecked Sendable {       // every stored value is protected by `lock`
    private let lock = NSLock()
    private var rules: PointerGuard
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var isInCorner = false, isAsking = false
    private let cornerReached, topBarAsked: @Sendable () -> Void

    /// Both are called on the thread of the pointer: `cornerReached` once each time the pointer goes into a hot corner at the top,
    /// and `topBarAsked` once each time it touches the top edge with Option held.
    init(rules: PointerGuard, cornerReached: @escaping @Sendable () -> Void, topBarAsked: @escaping @Sendable () -> Void) {
        self.rules = rules
        self.cornerReached = cornerReached
        self.topBarAsked = topBarAsked
    }

    func update(_ new: PointerGuard) { lock.withLock { rules = new } }

    /// Returns false when macOS refuses, which means the permission is missing.
    func start() -> Bool {
        guard lock.withLock({ port == nil }) else { return true }
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            // This thread handles every movement and never ends, so nothing else would clear its temporary memory.
            if let info { autoreleasepool { Unmanaged<PointerGuardTap>.fromOpaque(info).takeUnretainedValue().handle(type, event) } }
            return Unmanaged.passUnretained(event)
        }
        let me = Unmanaged.passUnretained(self).toOpaque()
        // The first location acts before macOS tracks the pointer. The second is the fallback.
        guard let port = [CGEventTapLocation.cghidEventTap, .cgSessionEventTap].lazy.compactMap({
            CGEvent.tapCreate(tap: $0, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: callback, userInfo: me)
        }).first else { return false }
        lock.withLock { self.port = port }
        let thread = Thread { [weak self] in
            guard let self else { return }
            let source = lock.withLock { self.port.flatMap { CFMachPortCreateRunLoopSource(nil, $0, 0) } }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            lock.withLock { loop = CFRunLoopGetCurrent() }
            CFRunLoopRun()
        }
        thread.name = "app.unibar.pointer-guard"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    /// Call this before letting go of the object.
    func stop() {
        lock.withLock {
            if let port {
                CGEvent.tapEnable(tap: port, enable: false)
                CFMachPortInvalidate(port)
            }
            if let loop { CFRunLoopStop(loop) }
            port = nil
            loop = nil
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.withLock { if let port { CGEvent.tapEnable(tap: port, enable: true) } }
            return
        }
        let point = event.location
        let rules = lock.withLock { rules }, optionHeld = event.flags.contains(.maskAlternate)
        let allowed = rules.adjusted(point, optionHeld: optionHeld, buttonDown: type != .mouseMoved)
        let isCorner = rules.isOnlyForCorner(allowed, optionHeld: optionHeld)
        let asks = rules.asksForTopBar(allowed, optionHeld: optionHeld)
        let isNew = lock.withLock { () -> (corner: Bool, asks: Bool) in
            defer { (isInCorner, isAsking) = (isCorner, asks) }
            return (isCorner && !isInCorner, asks && !isAsking)
        }
        if isNew.corner { cornerReached() }
        if isNew.asks { topBarAsked() }
        if allowed != point { event.location = allowed }
    }
}
