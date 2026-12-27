import AppKit
import Observation
import UniBarCore

/// What the apps have to say while the user is somewhere else, and whether the user was away. `BadgeReader` tells it what the Dock shows.
@MainActor @Observable final class NewsStore {
    private(set) var desk = NewsDesk()
    /// Windows the user wants to hear about.
    private(set) var watched: Set<CGWindowID> = []
    @ObservationIgnored private(set) var away = AwayWatch()

    /// Windows that have changed their title at least once. Only they can tell something.
    @ObservationIgnored private var lively: Set<CGWindowID> = []
    @ObservationIgnored private var titles: [CGWindowID: String] = [:]
    @ObservationIgnored private var changes: [CGWindowID: TitleWatch] = [:]
    @ObservationIgnored private var checking: Task<Void, Never>?
    @ObservationIgnored private let windows: WindowStore
    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var isFollowing = false

    init(windows: WindowStore) {
        self.windows = windows
        windows.onEvent { [weak self] event in self?.handle(event) }
    }

    func start() { isOn = true; follow(); if !changes.isEmpty { check() } }
    func stop() { isOn = false; checking?.cancel() }

    static func id(_ pid: pid_t) -> String? { NSRunningApplication(processIdentifier: pid).map { AppStore.id($0) } }
    private static var uptime: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: What happens

    /// A window that comes to the front has been seen, with everything its app had to say.
    private func follow() {
        guard isOn, !isFollowing else { return }
        isFollowing = true
        withObservationTracking { _ = windows.activeID } onChange: { [weak self] in
            Task { @MainActor in
                self?.isFollowing = false
                self?.follow()
                self?.lookedAtFront()
            }
        }
    }

    func lookedAtFront() {
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        seen(AppStore.id(app), window: windows.activeID)
    }

    func seen(_ app: String, window: CGWindowID?) { change { $0.seen(app, window: window.map(Int.init)) } }

    /// Every change of the desk redraws the row of apps, so nothing is written when nothing changes.
    func change(_ edit: (inout NewsDesk) -> Void) {
        var new = desk
        edit(&new)
        if new != desk { desk = new }
    }

    private func handle(_ event: WindowEvent) {
        switch event {
        case .renamed(let window):
            defer { titles[window.id] = window.title }
            // Some titles are empty for a moment while a window opens. A window from before UniBar's start has no old title here.
            if let old = titles[window.id], old.isEmpty || old == window.title { return }
            lively.insert(window.id)
            guard watched.contains(window.id) else { return }
            changes[window.id, default: TitleWatch()].changed(at: Self.uptime)
            check()
        case .created(let window): titles[window.id] = window.title
        case .closed(let id):
            (titles[id], changes[id]) = (nil, nil)
            lively.remove(id)
            if watched.contains(id) { watched.remove(id) }
            change { $0.closed(window: Int(id)) }
        case .moved, .resized: break
        }
    }

    // MARK: Tell Me When It Changes

    func canTell(_ window: CGWindowID) -> Bool { lively.contains(window) || watched.contains(window) }

    func toggleWatch(_ window: CGWindowID) {
        changes[window] = nil
        if watched.remove(window) == nil { watched.insert(window) }
    }

    /// Looks once a title has had the time to rest. Nothing runs while no watched title moves.
    private func check() {
        guard checking == nil else { return }
        checking = Task { [weak self] in
            while !Task.isCancelled, let self, !changes.isEmpty {
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { tell() }
            }
            self?.checking = nil
        }
    }

    private func tell() {
        for (id, watch) in changes where watch.isDue(at: Self.uptime) {
            changes[id] = nil
            // The user who is looking at the window has seen it. The watch goes on, because the real end may come later.
            guard let pid = windows.owner(of: id), let app = Self.id(pid), id != windows.activeID || !windows.isInFront(pid) else { continue }
            watched.remove(id)
            change { $0.add(.changed, app: app, window: Int(id), at: .now) }
        }
    }

    // MARK: Since You Left

    /// Asked every few seconds. The time of the last key, click or movement says it all, also across the lock screen.
    func tick() {
        guard let any = CGEventType(rawValue: .max) else { return }
        var new = away
        new.tick(idle: CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any), window: windows.activeID.map(Int.init), at: .now)
        away = new
    }
    func looked() { if away.last != nil { away.seen() } }

    #if DEBUG
    /// Shows an example, for drawings.
    func pretend(_ items: [AppNews], away: AwayWatch) {
        desk = NewsDesk()
        for item in items { desk.add(item.sign, app: item.app, window: item.window, at: item.at) }
        self.away = away
    }
    #endif
}
