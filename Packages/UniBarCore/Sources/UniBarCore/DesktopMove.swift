/// How many desktops to move, and in which direction.
public enum DesktopMove: Equatable, Sendable {
    case left(Int), right(Int)
    public static func between(_ current: Int, and target: Int) -> DesktopMove? {
        target == current ? nil : target < current ? .left(current - target) : .right(target - current)
    }
}

/// Scrolling over the desktop numbers. A mouse wheel moves one desktop with each click, a trackpad one with each swipe.
public struct DesktopScroll: Sendable {
    private var total = 0.0
    private var last = -Double.infinity
    private var hasStepped = false
    public init() {}

    /// -1 for the desktop on the left, 1 for the one on the right, nil for not enough yet. Only trackpads tell when a swipe begins.
    public mutating func add(_ delta: Double, isPrecise: Bool, began: Bool, hasPhase: Bool, at now: Double) -> Int? {
        if began { (total, hasStepped) = (0, false) }
        guard delta != 0, !(hasPhase && hasStepped) else { return nil }
        if now - last > 0.4 { total = 0 }
        total += delta
        last = now
        guard abs(total) >= (isPrecise ? 30 : 0.1) else { return nil }
        defer { total = 0 }
        hasStepped = hasPhase
        return total > 0 ? -1 : 1
    }
}
