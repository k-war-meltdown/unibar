import Foundation

/// All reads, mutations and saves share one ordered queue, including the final quit barrier.
public final class HistoryFile: Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "app.unibar.history", qos: .utility)
    public init(url: URL) { self.url = url }

    private func read() throws -> WorkHistory {
        do { return try JSONDecoder().decode(WorkHistory.self, from: Data(contentsOf: url)) }
        catch CocoaError.fileReadNoSuchFile { return WorkHistory() }
    }

    public func load() async throws -> WorkHistory {
        try await withCheckedThrowingContinuation { answer in
            queue.async { [self] in answer.resume(with: Result { try read() }) }
        }
    }

    public func save(_ history: WorkHistory) {
        queue.async { [self] in
            do { try history.save(to: url) } catch { NSLog("UniBar: the history could not be saved: %@", error.localizedDescription) }
        }
    }

    public func forgetWindows() {
        queue.async { [self] in
            do {
                var history = try read()
                history.windows = []
                try history.save(to: url)
            } catch { NSLog("UniBar: could not clear window history: %@", error.localizedDescription) }
        }
    }

    public func flush() async {
        await withCheckedContinuation { answer in queue.async { answer.resume() } }
    }
}

extension WorkHistory {
    public struct RemovedWindow: Sendable {
        fileprivate let window: ClosedWindow
        fileprivate let generation: Int
    }

    /// The launcher may still be showing an older row for a recently closed window.
    public mutating func removeForUndo(_ window: ClosedWindow, generation: Int) -> RemovedWindow? {
        guard windows.contains(window) else { return nil }
        windows.removeAll { $0 == window }
        return RemovedWindow(window: window, generation: generation)
    }

    public mutating func restore(_ removal: RemovedWindow, generation: Int, settings: UniBarSettings, now: Date) -> Bool {
        let window = removal.window
        guard generation == removal.generation, settings.showContinue, settings.remembersWindows,
              !settings.continueSkips.contains(window.app), !windows.contains(where: { $0.id == window.id }) else { return false }
        windows.append(window)
        windows = recentWindows(at: now)
        return true
    }

    /// Keep only the removed rows for Undo. Work recorded since then always wins.
    public mutating func removeForUndo(app: String) -> WorkHistory {
        let removed = WorkHistory(files: files.filter { $0.app == app }, windows: windows.filter { $0.app == app })
        forget(app: app)
        return removed
    }

    public mutating func restoreMissing(_ removed: WorkHistory, includeWindows: Bool) {
        let paths = Set(files.map(\.path))
        files += removed.files.filter { !paths.contains($0.path) }
        if includeWindows {
            let ids = Set(windows.map(\.id))
            windows += removed.windows.filter { !ids.contains($0.id) }
        }
    }
}
