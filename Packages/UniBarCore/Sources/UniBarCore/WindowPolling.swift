/// Notifications can arrive faster than the window server can answer, including while its window is absent.
/// Retain the next allowed check across bursts so restarting a watcher cannot bypass the backoff.
public struct NoticePolling: Sendable {
    private var lastMiss: ContinuousClock.Instant?
    private var misses = 0
    public private(set) var nextCheck: ContinuousClock.Instant?
    private var lastDiscovery: ContinuousClock.Instant?

    public init() {}

    public mutating func shouldDiscover(tracking: Bool, requested: Bool, now: ContinuousClock.Instant) -> Bool {
        if tracking, let lastDiscovery, now - lastDiscovery < .milliseconds(requested ? 125 : 500) { return false }
        lastDiscovery = now
        return true
    }

    /// The first few retries cover the delay between an AX event and a newly visible banner.
    /// After that, wait for an event. A continuous stream of irrelevant events gets at most four checks per second.
    public mutating func missed(at now: ContinuousClock.Instant) -> Bool {
        if let lastMiss, now - lastMiss > .seconds(1) { misses = 0 }
        lastMiss = now
        let delays = [16, 32, 64, 100, 250]
        nextCheck = now + .milliseconds(delays[misses])
        guard misses < delays.count - 1 else { return false }
        misses += 1
        return true
    }

    public mutating func found(at now: ContinuousClock.Instant, quiet: Duration) {
        misses = 0
        lastMiss = nil
        nextCheck = now + .milliseconds(quiet < .milliseconds(100) ? 16 : quiet < .seconds(1) ? 24 : 50)
    }
}

/// Cumulative waits cover the usual first frame and slower cross-desktop animations without busy polling.
public enum PanelPolling {
    public static let delays = [6, 12, 24, 40, 60, 80, 80, 100].map { Duration.milliseconds($0) }
}
