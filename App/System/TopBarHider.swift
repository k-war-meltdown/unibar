import AppKit

/// Keeps the real top bar invisible while something is open that makes macOS slide it in: a tray panel that UniBar opened,
/// Notification Center, or the pointer in a hot corner at the top. Also while the app in front holds the bar out, see `TopBarWatch`.
/// Known cost: the app-control mark inside the bar is hidden for that time too.
/// macOS undoes it by itself when UniBar ends.
@MainActor final class TopBarHider {
    static let shared = TopBarHider()
    private struct Reason { let isOpen: @MainActor () -> Bool; let patience: Int; var steps = 0; var closedFor = 0 }
    private var reasons: [Reason] = []
    private var task: Task<Void, Never>?
    private(set) var isHiding = false
    /// The app in front holds the bar out although the user hides it. Only `TopBarWatch` sets this.
    var isHeldOut = false { didSet { if isHeldOut || oldValue { apply() } } }

    private func apply() { _ = PrivateCalls.setTopBarAlpha(isHiding || isHeldOut ? 0 : 1) }

    /// Call right before the click. `isOpen` tells whether it still shows. `patience` is how many fifths of a second it gets to open.
    /// Several can be open at the same time, and the top bar stays hidden until the last one is closed.
    func hide(patience: Int = 10, while isOpen: @escaping @MainActor () -> Bool) {
        reasons.append(Reason(isOpen: isOpen, patience: patience))
        isHiding = true
        apply()
        guard task == nil else { return }
        task = Task {
            while true {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                for i in reasons.indices {
                    reasons[i].steps += 1
                    reasons[i].closedFor = reasons[i].isOpen() ? 0 : reasons[i].closedFor + 1
                }
                // The bar needs almost a second to slide away. At most five minutes, whatever happens.
                reasons.removeAll { $0.closedFor >= ($0.steps < $0.patience ? $0.patience : 4) || $0.steps >= 1500 }
                if reasons.isEmpty { break }
                apply()       // macOS clears it now and then
            }
            show()
        }
    }

    /// Also called at once when the user asks for the real top bar.
    func show() {
        task?.cancel()
        task = nil
        reasons = []
        guard isHiding else { return }
        isHiding = false
        apply()
    }

    /// The pointer went into a hot corner. macOS runs its action and slides the top bar in as well, which nobody asked for.
    func pointerInCorner() {
        hide(patience: 1) {
            let point = NSEvent.mouseLocation
            let isAtTop = NSScreen.screens.contains { $0.frame.insetBy(dx: -1, dy: -1).contains(point) && $0.frame.maxY - point.y < 60 }
            return isAtTop && !NSEvent.modifierFlags.contains(.option)
        }
    }
}

/// Shows the real top bar while Apple's panel of a pill is open. macOS draws that panel as a part of the top bar, so with a hidden
/// top bar nobody would see it.
@MainActor final class TopBarReveal {
    static let shared = TopBarReveal()
    private var task: Task<Void, Never>?
    private(set) var isShowing = false

    /// `isOpen` tells whether the panel still shows. The bar goes away with it, and after five minutes in any case.
    func show(while isOpen: @escaping @MainActor () -> Bool) {
        task?.cancel()
        isShowing = PrivateCalls.setTopBarShown(true)
        task = Task {
            var closedFor = 0
            for step in 0..<1500 {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
                closedFor = isOpen() ? 0 : closedFor + 1
                if closedFor >= (step < 10 ? 10 : 2) { break }
            }
            stop()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        guard isShowing else { return }
        isShowing = false
        PrivateCalls.setTopBarShown(false)
    }
}
