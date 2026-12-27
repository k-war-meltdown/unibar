import AppKit
import Observation

/// Whether something plays now, and who plays it. Titles, pictures and buttons are in macOS's own Now Playing, which stands in the bar.
/// Music and Spotify announce their tracks. Of every other player, such as a browser, macOS tells only who plays.
@MainActor @Observable final class MediaStore {
    /// The two players that announce their track.
    enum Player: String, CaseIterable, Sendable {
        case music = "com.apple.Music", spotify = "com.spotify.client"
        var name: String { self == .music ? "Music" : "Spotify" }
        var notice: String { self == .music ? "com.apple.Music.playerInfo" : "com.spotify.client.PlaybackStateChanged" }
    }

    private(set) var player: Player?
    private(set) var title = ""
    private(set) var artist = ""
    private(set) var isPlaying = false
    @ObservationIgnored private var initialRead: Task<Void, Never>?
    @ObservationIgnored private var watches: [DistributedWatch] = []
    @ObservationIgnored private var observation: NSKeyValueObservation?

    /// The last audible app when no track information is available.
    private(set) var source: (pid: pid_t, name: String, icon: NSImage?)?
    /// macOS shows its own pill, so something can be controlled.
    var hasPill = false { didSet { if !hasPill, oldValue, !isPlaying { source = nil } } }
    @ObservationIgnored private var audio: AudioWatch?
    /// Called when an app starts or stops playing: macOS's pill comes or goes a moment later.
    @ObservationIgnored var audioChanged: () -> Void = {}

    private var hasTrack: Bool { player != nil && !title.isEmpty }

    func start() {
        stop()
        watches = Player.allCases.map { player in
            DistributedWatch(player.notice) { [weak self] info in
                self?.initialRead?.cancel()
                self?.update(player, state: info["Player State"] ?? "", title: info["Name"] ?? "", artist: info["Artist"] ?? "")
            }
        }
        observation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.forgetClosedPlayer() }
        }
        forgetClosedPlayer()
        let audio = AudioWatch { [weak self] in self?.heard($0) }
        audio.start()
        self.audio = audio
        initialRead = Task { await readNow() }
    }

    func stop() {
        initialRead?.cancel()
        initialRead = nil
        watches.forEach { $0.stop() }
        watches = []
        observation = nil
        audio?.stop()
        audio = nil
        source = nil
        clear()
    }

    private func heard(_ pid: pid_t?) {
        defer { audioChanged() }
        guard let pid, let app = NSRunningApplication(processIdentifier: pid) else { if !hasTrack { isPlaying = false }; return }
        // An already playing app may have sent its last announcement before UniBar started.
        // Fall back to its process when Automation is unavailable.
        if let player, player.rawValue == app.bundleIdentifier { return }
        if hasTrack, isPlaying { return }
        if hasTrack { clear() }
        source = (pid, app.localizedName ?? "App", app.icon)
        isPlaying = true
    }

    private static func isRunning(_ player: Player) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).isEmpty
    }
    private func forgetClosedPlayer() {
        if let player, !Self.isRunning(player) { clear() }
        if let source, NSRunningApplication(processIdentifier: source.pid) == nil { self.source = nil; if !hasTrack { isPlaying = false } }
    }

    private func clear() {
        player = nil
        title = ""
        artist = ""
        isPlaying = false
    }

    private func update(_ source: Player, state: String, title newTitle: String, artist newArtist: String) {
        let state = state.lowercased(), plays = state == "playing"
        // The first notice after startup can be Pause from a player known only by its audio process.
        if source != player, isPlaying, !plays {
            guard player == nil, let fallback = self.source,
                  NSRunningApplication(processIdentifier: fallback.pid)?.bundleIdentifier == source.rawValue else { return }
            self.source = nil
            isPlaying = false
        }
        guard plays || state == "paused" else { if source == player { clear() }; return }
        self.source = nil
        player = source
        title = newTitle.isEmpty ? source.name : newTitle
        artist = newArtist
        isPlaying = plays
    }

    /// A player that was already playing before UniBar opened. Only when the user has allowed it before; this never asks.
    private func readNow() async {
        for source in Player.allCases where Self.isRunning(source) {
            guard !Task.isCancelled, player == nil || !isPlaying else { return }
            guard await ControlWork.mayControl(source.rawValue) else { continue }
            guard !Task.isCancelled, Self.isRunning(source) else { continue }
            let answer = await ControlWork.script("""
                tell application id "\(source.rawValue)" to return (player state as text) & linefeed & (name of current track) & linefeed & \
                (artist of current track)
                """)
            guard !Task.isCancelled, Self.isRunning(source) else { continue }
            let lines = answer.output.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if answer.isOK, lines.count >= 3 { update(source, state: lines[0], title: lines[1], artist: lines[2]) }
        }
    }
}
