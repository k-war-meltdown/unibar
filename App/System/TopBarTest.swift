import AppKit
import Observation

/// Live test: makes the real top bar invisible for one minute, then shows it again.
/// It must not become a feature unless every macOS mark stays visible while it is on.
@MainActor @Observable final class TopBarTest {
    static let shared = TopBarTest()
    private(set) var secondsLeft = 0
    private(set) var note = ""
    @ObservationIgnored private var task: Task<Void, Never>?

    func start() {
        guard task == nil else { return }
        guard PrivateCalls.setTopBarAlpha(0) else { note = "This macOS does not have the call, or refused it."; return }
        note = "Look at the top right corner: every camera, microphone, recording and app-control mark must still show."
        task = Task {
            for left in stride(from: 60, to: 0, by: -1) {
                secondsLeft = left
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { break }
                _ = PrivateCalls.setTopBarAlpha(0)      // macOS clears it after Mission Control and desktop changes
            }
            finish()
        }
    }

    func stop() { task?.cancel(); finish() }

    private func finish() {
        _ = PrivateCalls.setTopBarAlpha(1)
        secondsLeft = 0
        task = nil
        note = "The test is over. The real top bar works as before."
    }
}
