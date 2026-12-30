import Synchronization

/// A capture queue can get ahead of the display. Only the newest picture still needs to be drawn.
public final class LatestPicture<Picture: Sendable>: Sendable {
    private struct State {
        var picture: Picture?
        var stopped = false
    }
    private let state = Mutex(State())

    public init() {}

    /// True asks the caller to schedule a draw. Replacements use the draw already waiting.
    public func offer(_ picture: Picture) -> Bool {
        state.withLock { state in
            guard !state.stopped else { return false }
            let needsDraw = state.picture == nil
            state.picture = picture
            return needsDraw
        }
    }

    public func take() -> Picture? {
        state.withLock { state in
            defer { state.picture = nil }
            return state.picture
        }
    }

    public func stop() {
        state.withLock { state in
            state.stopped = true
            state.picture = nil
        }
    }
}
