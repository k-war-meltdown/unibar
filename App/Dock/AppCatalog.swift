import AppKit
import Observation
import UniBarCore

/// One installed app.
struct CatalogApp: Identifiable, Equatable, Sendable {
    var id: String          // the bundle ID
    var name: String
    var url: URL
}

/// Tells when something is added to, removed from or renamed in one folder.
@MainActor final class FolderWatch {
    private var source: (any DispatchSourceFileSystemObject)?
    private var waiting: Task<Void, Never>?
    private let delay: Duration
    private let changed: @MainActor () -> Void

    /// Events that arrive within `delay` are combined. A folder that cannot be opened is not watched.
    init(_ folder: URL, delay: Duration, changed: @escaping @MainActor () -> Void) {
        self.delay = delay
        self.changed = changed
        let file = Darwin.open(folder.path, O_EVTONLY)
        guard file >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: file, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.arrived() } }
        source.setCancelHandler { _ = Darwin.close(file) }
        source.resume()
        self.source = source
    }

    private func arrived() {
        guard waiting == nil else { return }
        waiting = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.waiting = nil
            self?.changed()
        }
    }

    func stop() {
        waiting?.cancel()
        waiting = nil
        source?.cancel()
        source = nil
    }

    isolated deinit { stop() }
}

/// Every installed app, for the launcher.
@MainActor @Observable final class AppCatalog {
    private(set) var apps: [CatalogApp] = []
    @ObservationIgnored private var watches: [FolderWatch] = []
    @ObservationIgnored private var scanning: Task<Void, Never>?

    nonisolated private static let folders = [
        URL(filePath: "/Applications"), URL(filePath: "/Applications/Utilities"),
        URL(filePath: "/System/Applications"), URL(filePath: "/System/Applications/Utilities"),
        URL.homeDirectory.appending(path: "Applications"), URL(filePath: "/System/Library/CoreServices/Applications")
    ]

    func start() {
        stop()
        watches = Self.folders.map { folder in
            FolderWatch(folder, delay: .seconds(1)) { [weak self] in self?.scan(again: true) }
        }
        scan(again: false)
    }

    func stop() {
        watches.forEach { $0.stop() }
        watches = []
        scanning?.cancel()
    }

    /// `again` looks once more a little later: a large app that is still being copied has no name yet.
    private func scan(again: Bool) {
        scanning?.cancel()
        scanning = Task { [weak self] in
            for delay in again ? [0, 8] : [0] {
                try? await Task.sleep(for: .seconds(delay))
                if Task.isCancelled { return }
                let found = await Task.detached(priority: .utility) { Self.installed() }.value
                if Task.isCancelled { return }
                if let self, found != self.apps { self.apps = found }
            }
        }
    }

    nonisolated private static func installed() -> [CatalogApp] {
        var found: [String: CatalogApp] = [:]
        func add(_ url: URL) {
            guard let id = Bundle(url: url)?.bundleIdentifier, found[id] == nil, id != Bundle.main.bundleIdentifier else { return }
            found[id] = CatalogApp(id: id, name: AppStore.name(of: url), url: url)
        }
        func look(in folder: URL, depth: Int) {
            let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                     options: [.skipsHiddenFiles])
            for item in items ?? [] {
                if item.pathExtension == "app" { add(item); continue }
                let isFolder = (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isFolder, depth < 2 { look(in: item, depth: depth + 1) }
            }
        }
        for folder in folders { look(in: folder, depth: 1) }
        add(URL(filePath: "/System/Library/CoreServices/Finder.app"))
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// All apps by name. Apps on the bar are added too, because they can live in any folder.
    func all(with entries: [AppEntry]) -> [CatalogApp] {
        let known = Set(apps.map(\.id))
        let extra = entries.filter { !known.contains($0.id) && $0.url.pathExtension == "app" }
            .map { CatalogApp(id: $0.id, name: $0.name, url: $0.url) }
        return extra.isEmpty ? apps : (apps + extra).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The best match first. Equal matches are ordered by how often the user opened them from UniBar.
    @concurrent nonisolated static func matches(_ query: String, in list: [CatalogApp], counts: [String: Int], limit: Int) async -> [CatalogApp] {
        guard limit > 0, !Task.isCancelled else { return [] }
        var scored: [(app: CatalogApp, score: Int, count: Int, order: Int)] = []
        for (order, app) in list.enumerated() {
            if Task.isCancelled { return [] }
            if let score = SearchRank.score(app.name, for: query) { scored.append((app, score, counts[app.id] ?? 0, order)) }
        }
        return scored.sorted { ($0.score, -$0.count, $0.order) < ($1.score, -$1.count, $1.order) }.prefix(limit).map(\.app)
    }
}
