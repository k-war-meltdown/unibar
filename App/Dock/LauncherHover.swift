import AppKit
import UniBarCore

/// A single pending selection per launcher. Crossing a row on the way to Info leaves the file alone.
@MainActor final class LauncherHover {
    private var pointer = NSEvent.mouseLocation

    func hold() {
        cancel()
        pointer = NSEvent.mouseLocation
    }

    private var pending: String?
    private var origin = CGPoint.zero
    private var deadline = ContinuousClock.now
    private var wait: Task<Void, Never>?

    func enter(_ id: String, model: ContinueModel, changed: @escaping @MainActor () -> Void) {
        let now = NSEvent.mouseLocation
        guard pointer != now else { return }
        pointer = now
        if pending == id {
            if !RowSelection.settled(from: origin, to: now) {
                origin = now
                deadline = .now + .milliseconds(160)
            }
            return
        }
        cancel()
        guard model.selected != id else { return }
        guard model.selectedFile != nil else {
            if model.point(at: id) { changed() }
            return
        }
        let original = model.selected
        pending = id
        origin = now
        deadline = .now + .milliseconds(160)
        wait = Task { [weak self, weak model] in
            // Movement can extend the deadline while this task sleeps, even if the pointer
            // doubles back to its starting point before the first deadline.
            while let until = self?.deadline, until > .now {
                do { try await Task.sleep(until: until, clock: .continuous) }
                catch { return }
            }
            guard !Task.isCancelled, let self, let model, pending == id else { return }
            pending = nil
            wait = nil
            guard model.resultsAreCurrent, model.selected == original,
                  RowSelection.settled(from: origin, to: NSEvent.mouseLocation) else { return }
            if model.point(at: id) { changed() }
        }
    }

    func leave(_ id: String) { if pending == id { cancel() } }
    func cancel() {
        wait?.cancel()
        wait = nil
        pending = nil
    }
}
