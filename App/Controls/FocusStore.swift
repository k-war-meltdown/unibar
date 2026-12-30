import Foundation
import Intents
import Observation

/// Whether a Focus is on, and the user's own shortcuts that change it. macOS gives apps no direct way to switch a Focus.
@MainActor @Observable final class FocusStore {
    private(set) var isFocused: Bool?       // nil when macOS does not say
    private(set) var access = INFocusStatusAuthorizationStatus.notDetermined
    private(set) var available: [String] = []       // every shortcut on this Mac
    private(set) var isLoading = false
    private(set) var running: String?
    private(set) var problem: String?
    @ObservationIgnored private let settings: SettingsStore

    init(settings: SettingsStore) { self.settings = settings }

    /// The shortcuts the user picked.
    var chosen: [String] { settings.value.focusShortcuts }

    func start() { refresh() }
    func stop() {}      // nothing runs by itself: macOS sends no notice, so the state is read when a popover opens

    func refresh() {
        problem = nil
        access = INFocusStatusCenter.default.authorizationStatus
        isFocused = access == .authorized ? INFocusStatusCenter.default.focusStatus.isFocused : nil
    }

    /// Lets macOS ask the user. Called only from the button that explains why.
    func askForState() {
        INFocusStatusCenter.default.requestAuthorization { @Sendable [weak self] _ in Task { @MainActor in self?.refresh() } }
    }

    func loadShortcuts() async {
        guard !isLoading else { return }
        isLoading = true
        problem = nil
        let result = await ControlWork.tool("/usr/bin/shortcuts", ["list"], timeout: .seconds(30), outputLimit: 16 * 1_048_576)
        isLoading = false
        guard result.isOK, !result.outputTruncated else {
            problem = result.outputTruncated ? "The shortcut list is too large to show in full." : "Your shortcuts could not be read."
            return
        }
        available = result.output.split(separator: "\n").map(String.init)
    }

    func choose(_ name: String) { settings.toggle(name, in: \.focusShortcuts) }

    func run(_ name: String) {
        guard running == nil else { return }
        running = name
        problem = nil
        Task {
            let result = await ControlWork.tool("/usr/bin/shortcuts", ["run", "--", name], outputLimit: 0)
            running = nil
            refresh()
            if !result.isOK { problem = "“\(name)” did not run. Try it in the Shortcuts app." }
        }
    }

    var text: String {
        switch isFocused {
        case true?: "On"
        case false?: "Off"
        case nil: ""
        }
    }
}
