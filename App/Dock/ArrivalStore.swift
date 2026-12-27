import AppKit
import Observation
import UniBarCore

/// Knows the new files in Downloads and in the folder for screenshots. They are listed with a small preview,
/// and never moved or remembered.
/// UniBar looks into these folders only after the user has agreed.
@MainActor @Observable final class ArrivalStore {
    private(set) var files: [ArrivedFile] = []
    /// Folders macOS does not let UniBar look into.
    private(set) var closed: [String] = []
    @ObservationIgnored private let settings: SettingsStore
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isFollowing = false
    @ObservationIgnored private var wasWanted = false
    @ObservationIgnored private var watches: [SaveWatch] = []
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var readsAgain = false
    /// How many launchers are open. The folders are watched only then, because a long download would cause work all the time.
    @ObservationIgnored private var viewers = 0

    private var isWanted: Bool { isOn && settings.value.readsArrivals }

    init(settings: SettingsStore) { self.settings = settings }

    func start() {
        guard !isOn else { return }
        isOn = true
        follow()
        settingsChanged()
    }

    func stop() {
        isOn = false
        wasWanted = false
        watches = []
    }

    func opened() async {
        viewers += 1
        await read()
    }

    func closedAgain() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { watches = [] }
    }

    private func follow() {
        guard isOn, !isFollowing else { return }
        isFollowing = true
        withObservationTracking { _ = settings.value } onChange: { [weak self] in
            Task { @MainActor in
                self?.isFollowing = false
                self?.follow()
                self?.settingsChanged()
            }
        }
    }

    private func settingsChanged() {
        guard isOn, isWanted != wasWanted else { return }
        wasWanted = isWanted
        Task { await read() }
    }

    /// Several requests at once share one look, because macOS may be asking the user meanwhile.
    func read() async {
        if let reading { readsAgain = true; await reading.value; return }
        let task = Task {
            repeat {
                readsAgain = false
                await look()
            } while readsAgain
            reading = nil
        }
        reading = task
        await task.value
    }

    private func look() async {
        guard isWanted else {
            watches = []
            if isOn { (files, closed) = ([], []) }
            return
        }
        let folders = Self.folders(), found = await FileFacts.arrivals(in: folders)
        guard isWanted else { readsAgain = isOn; return }
        if found.files != files { files = found.files }
        if found.closed != closed { closed = found.closed }
        // Watching starts after the first look, so that macOS asks its question only once.
        let open = viewers > 0 ? found.open : []
        if watches.map(\.path) != open {
            watches = open.map { path in SaveWatch(path, every: 2) { [weak self] in Task { await self?.read() } } }
        }
    }

    /// Downloads, and the place where macOS puts screenshots: the Desktop, unless the user has chosen another one.
    private static func folders() -> [String] {
        let chosen = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String
        let shots = chosen.map { ($0 as NSString).expandingTildeInPath } ?? URL.desktopDirectory.path(percentEncoded: false)
        var folders: [String] = []
        for path in [URL.downloadsDirectory.path(percentEncoded: false), shots] {
            let clean = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
            if !folders.contains(clean) { folders.append(clean) }
        }
        return folders
    }

    #if DEBUG
    /// Shows examples while the block runs.
    func pretend(_ example: [ArrivedFile], _ block: () async -> Void) async {
        let real = (files, isOn)
        (files, isOn) = (example, false)
        await block()
        (files, isOn) = real
        follow()
        settingsChanged()
    }
    #endif
}
