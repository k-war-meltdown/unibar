import CoreGraphics
import Foundation
import UniBarCore

/// Applies `PointerGuard` to the real pointer. It runs on its own thread, so a busy app never makes the pointer lag.
final class PointerGuardTap: @unchecked Sendable {       // lifecycle on the main actor, shared values protected by lock
    private let lock = NSLock()
    private var rules: PointerGuard
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private var isInCorner = false, isAsking = false
    private let cornerReached, topBarAsked, stopped: @Sendable (PointerGuardTap) -> Void
    @MainActor private var used = false

    /// The pointer thread reports a hot corner, an Option touch at the top edge, or an unexpected loss of the tap.
    init(rules: PointerGuard, cornerReached: @escaping @Sendable (PointerGuardTap) -> Void,
         topBarAsked: @escaping @Sendable (PointerGuardTap) -> Void, stopped: @escaping @Sendable (PointerGuardTap) -> Void) {
        self.rules = rules
        self.cornerReached = cornerReached
        self.topBarAsked = topBarAsked
        self.stopped = stopped
    }

    func update(_ new: PointerGuard) { lock.withLock { rules = new } }

    // Construct the C callback outside start() so the pool body never inherits MainActor.
    nonisolated private static var eventCallback: CGEventTapCallBack {
        { _, type, event, info in
            // This thread handles every movement and never ends, so nothing else would clear its temporary memory.
            if let info { autoreleasepool { Unmanaged<PointerGuardTap>.fromOpaque(info).takeUnretainedValue().handle(type, event) } }
            return Unmanaged.passUnretained(event)
        }
    }

    /// Each run uses its own tap, so a delayed callback can never reach a replacement's port.
    @MainActor func start() -> Bool {
        guard !used else { return lock.withLock { loop != nil } }
        used = true
        let kinds: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = kinds.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let me = Unmanaged.passUnretained(self).toOpaque()
        // The first location acts before macOS tracks the pointer. The second is the fallback.
        guard let port = [CGEventTapLocation.cghidEventTap, .cgSessionEventTap].lazy.compactMap({
            CGEvent.tapCreate(tap: $0, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: Self.eventCallback, userInfo: me)
        }).first else { return false }
        lock.withLock { self.port = port }
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            // The event callback's userInfo is unretained. Hold it until the source has been removed.
            withExtendedLifetime(self) { run(ready: ready) }
        }
        thread.name = "app.unibar.pointer-guard"
        thread.qualityOfService = .userInteractive
        thread.start()
        let started = ready.wait(timeout: .now() + .milliseconds(500)) == .success
            && lock.withLock { loop != nil } && CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
        if !started { stop() }
        return started
    }

    private func run(ready: DispatchSemaphore) {
        guard let port = lock.withLock({ port }), let source = CFMachPortCreateRunLoopSource(nil, port, 0),
              let current = CFRunLoopGetCurrent() else {
            ready.signal()
            return
        }
        CFRunLoopAddSource(current, source, .commonModes)
        defer { CFRunLoopRemoveSource(current, source, .commonModes) }
        guard CFRunLoopContainsSource(current, source, .defaultMode), CFMachPortIsValid(port) else {
            ready.signal()
            return
        }
        // Signal from *inside* the run loop. A stop before CFRunLoopRun would otherwise be lost.
        CFRunLoopPerformBlock(current, CFRunLoopMode.defaultMode.rawValue) { [weak self] in
            let cancelled = self?.lock.withLock {
                guard let self, self.port != nil else { return true }
                self.loop = CFRunLoopGetCurrent()
                return false
            } ?? true
            if cancelled { CFRunLoopStop(CFRunLoopGetCurrent()) }
            ready.signal()
        }
        // A dead port need not deliver a disabled event. Poll from the worker even when
        // the mouse isn't moving, and relinquish the hidden menu bar on any unexpected exit.
        while lock.withLock({ self.port != nil }) {
            let result = CFRunLoopRunInMode(.defaultMode, 1, false)
            guard result == .timedOut, CFMachPortIsValid(port), CGEvent.tapIsEnabled(tap: port) else { break }
        }
        let unexpected = lock.withLock {
            loop = nil
            return self.port != nil
        }
        if unexpected { stopped(self) }
    }

    /// Detach under the lock, invalidate outside it, and let the worker finish on its own.
    @MainActor func stop() {
        let (oldPort, oldLoop) = lock.withLock {
            let old = (port, loop)
            port = nil
            loop = nil
            return old
        }
        if let oldPort {
            CGEvent.tapEnable(tap: oldPort, enable: false)
            CFMachPortInvalidate(oldPort)
        }
        if let oldLoop { CFRunLoopStop(oldLoop) }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = lock.withLock({ port }) {
                CGEvent.tapEnable(tap: port, enable: true)
                if !CFMachPortIsValid(port) || !CGEvent.tapIsEnabled(tap: port) { CFRunLoopStop(CFRunLoopGetCurrent()) }
            }
            return
        }
        let point = event.location
        guard let rules = lock.withLock({ port == nil ? nil : rules }) else { return }
        let optionHeld = event.flags.contains(.maskAlternate)
        let allowed = rules.adjusted(point, optionHeld: optionHeld, buttonDown: type != .mouseMoved)
        let isCorner = rules.isOnlyForCorner(allowed, optionHeld: optionHeld)
        let asks = rules.asksForTopBar(allowed, optionHeld: optionHeld)
        let isNew = lock.withLock { () -> (corner: Bool, asks: Bool) in
            defer { (isInCorner, isAsking) = (isCorner, asks) }
            return (isCorner && !isInCorner, asks && !isAsking)
        }
        if isNew.corner { cornerReached(self) }
        if isNew.asks { topBarAsked(self) }
        if allowed != point { event.location = allowed }
    }
}
