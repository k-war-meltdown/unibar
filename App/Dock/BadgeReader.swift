import AppKit
import Observation

/// Reads unread numbers and progress from the hidden Dock, and notices apps that ask for attention.
@MainActor @Observable final class BadgeReader {
    private(set) var badges: [String: String] = [:]
    private(set) var progress: [String: Double] = [:]
    var wantsAttention: Set<String> { news.desk.apps(.asks) }
    @ObservationIgnored let news: NewsStore

    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var frontWatch: NSObjectProtocol?
    @ObservationIgnored private var listener: AttentionListener?
    @ObservationIgnored private var bundleIDs: [URL: String] = [:]
    @ObservationIgnored private var hasRead = false
    /// Never forgotten: what came while the screen was locked is news, too.
    @ObservationIgnored private var knowsBadges = false

    init(news: NewsStore) { self.news = news }

    func start() {
        stop()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                self?.news.tick()
                await self?.read()
                // While something runs, its end should not take long to show.
                try? await Task.sleep(for: .seconds(self?.progress.isEmpty == false ? 2 : 5))
            }
        }
        frontWatch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.frontChanged() }
            }
        let listener = AttentionListener { [weak self] id, wants in self?.heard(id, wants) }
        listener.start()
        self.listener = listener
    }

    func stop() {
        loop?.cancel()
        loop = nil
        if let frontWatch { NSWorkspace.shared.notificationCenter.removeObserver(frontWatch) }
        frontWatch = nil
        listener?.stop()
        listener = nil
        hasRead = false
    }

    /// For the launcher, which wants to know now.
    func lookNow() async { await read() }

    /// The user looked at this app, so its attention mark goes away.
    func seen(_ id: String) { news.seen(id, window: nil) }

    private var frontID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    private func frontChanged() {
        if let frontID { seen(frontID) }
        Task { await read() }
    }

    private func heard(_ id: String, _ wants: Bool) {
        if !wants { news.change { $0.remove(.asks, app: id) } } else if id != frontID { news.change { $0.add(.asks, app: id, at: .now) } }
    }

    private func read() async {
        guard loop != nil, Permission.isGiven,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return }
        let tiles = await AXClient.shared.dockTiles(dock.processIdentifier)
        guard loop != nil, !tiles.isEmpty else { return }       // the Dock may be restarting: keep what was known
        var newBadges: [String: String] = [:], newProgress: [String: Double] = [:]
        for tile in tiles {
            guard let id = bundleID(of: tile) else { continue }
            if let badge = tile.badge, !badge.isEmpty { newBadges[id] = badge }
            if let value = tile.progress, value.isFinite, value >= 0 { newProgress[id] = min(value > 1 ? value / 100 : value, 1) }
        }
        // Until macOS has reported attention itself, a new number counts as the signal.
        if hasRead, listener?.hasHeard != true {
            for (id, badge) in newBadges {
                guard let old = badges[id] else { heard(id, true); continue }
                if let a = Int(old), let b = Int(badge) { if b > a { heard(id, true) } } else if old != badge { heard(id, true) }
            }
        }
        hasRead = true
        let front = frontID
        news.change { desk in
            if knowsBadges { desk.read(badges: badges, now: newBadges, front: front, at: .now) }
            desk.read(progress: progress, now: newProgress, front: front, at: .now)
        }
        knowsBadges = true
        if newBadges != badges { badges = newBadges }
        if newProgress != progress { progress = newProgress }
        forgetClosedApps()
    }

    private func forgetClosedApps() {
        guard !news.desk.items.isEmpty else { return }
        news.change { $0.keep(Set(NSWorkspace.shared.runningApplications.map { AppStore.id($0) })) }
    }

    private func bundleID(of tile: DockTile) -> String? {
        guard let url = tile.url else {
            guard !tile.title.isEmpty else { return nil }
            let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            return regular.first { $0.localizedName == tile.title }?.bundleIdentifier
        }
        guard url.pathExtension == "app" else { return nil }        // folders and files have no badge
        if let known = bundleIDs[url] { return known }
        let id = Bundle(url: url)?.bundleIdentifier
        if let id { bundleIDs[url] = id }
        return id
    }
}

/// Runs Apple's own `lsappinfo` tool, which prints a line when an app asks for attention.
@MainActor private final class AttentionListener {
    /// True after at least one report could be understood.
    private(set) var hasHeard = false
    private let report: (String, Bool) -> Void
    private var process: Process?
    private var source: (any DispatchSourceRead)?
    private var pending = Data()
    private var record = ""
    private var finishing: Task<Void, Never>?
    private var restarting: Task<Void, Never>?
    private var isWanted = false
    private var quickEnds = 0
    private var startedAt = Date.distantPast
    nonisolated private static let tool = URL(filePath: "/usr/bin/lsappinfo")

    init(report: @escaping (String, Bool) -> Void) { self.report = report }

    func start() {
        guard !isWanted else { return }
        isWanted = true
        launch()
    }

    func stop() {
        isWanted = false
        restarting?.cancel()
        finishing?.cancel()
        if let process, process.isRunning { process.terminate() }
        process = nil
        source?.cancel()
        source = nil
    }

    /// The tool writes to a terminal device. Through a plain pipe its lines would wait in a buffer.
    private func launch() {
        let reader = posix_openpt(O_RDWR | O_NOCTTY)
        guard reader >= 0 else { return }
        guard grantpt(reader) == 0, unlockpt(reader) == 0, let name = ptsname(reader) else { _ = Darwin.close(reader); return }
        let writer = Darwin.open(name, O_RDWR | O_NOCTTY)
        guard writer >= 0 else { _ = Darwin.close(reader); return }

        let process = Process()
        process.executableURL = Self.tool
        process.arguments = ["listen", "+kLSNotifyApplicationWantsAttentionChanged", "forever"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle(fileDescriptor: writer, closeOnDealloc: false)
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { @Sendable [weak self] ended in
            let pid = ended.processIdentifier
            Task { @MainActor [weak self] in self?.ended(pid) }
        }
        do { try process.run() } catch {
            _ = Darwin.close(writer)
            _ = Darwin.close(reader)
            return
        }
        _ = Darwin.close(writer)
        self.process = process
        startedAt = .now
        pending = Data()
        record = ""

        _ = fcntl(reader, F_SETFL, O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: reader, queue: .main)
        source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.receive(from: reader) } }
        source.setCancelHandler { _ = Darwin.close(reader) }
        source.resume()
        self.source = source
    }

    /// Starts the tool again when it stops by itself, but not forever when it keeps failing.
    private func ended(_ pid: pid_t) {
        guard isWanted, process?.processIdentifier == pid else { return }
        process = nil
        source?.cancel()
        source = nil
        quickEnds = startedAt.timeIntervalSinceNow > -60 ? quickEnds + 1 : 0
        guard quickEnds < 5 else { return }
        restarting = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { self?.launch() }
        }
    }

    private func receive(from file: Int32) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = Darwin.read(file, &buffer, buffer.count)
        if count <= 0 {
            if count < 0, errno == EAGAIN || errno == EINTR { return }
            source?.cancel()
            source = nil
            return
        }
        pending.append(contentsOf: buffer.prefix(count))
        while let end = pending.firstIndex(of: 0x0A) {
            let line = String(bytes: pending[pending.startIndex..<end], encoding: .utf8) ?? ""
            pending = Data(pending[(end + 1)...])
            receive(line: line.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if pending.count > 65_536 { pending = Data() }
    }

    /// One report can take several lines, so it is read when no more lines arrive for a moment.
    private func receive(line: String) {
        if line.contains("Notification") || line.contains("kLSNotify") { finish() }
        if record.count < 8192 { record += line + "\n" }
        finishing?.cancel()
        finishing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { self?.finish() }
        }
    }

    private func finish() {
        let text = record
        record = ""
        guard let found = AttentionReport(text) else { return }
        if let id = found.bundleID {
            hasHeard = true
            report(id, found.wants)
        } else if let number = found.number {
            Task { [weak self] in
                let id = await Task.detached { Self.bundleID(ofNumber: number) }.value
                guard let self, isWanted, let id else { return }
                hasHeard = true
                report(id, found.wants)
            }
        }
    }

    /// Asks macOS which app has this application serial number.
    nonisolated private static func bundleID(ofNumber number: String) -> String? {
        let process = Process(), pipe = Pipe()
        process.executableURL = tool
        process.arguments = ["info", "-only", "bundleid", number]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        return AttentionReport.bundleID(in: String(bytes: data, encoding: .utf8) ?? "")
    }
}

/// What one report says. Apple does not document the format, so anything unclear is ignored.
private struct AttentionReport: Sendable {
    var bundleID: String?
    var number: String?         // for example "ASN:0x0-0x1a01a:"
    var wants: Bool

    init?(_ text: String) {
        guard text.contains("WantsAttention") else { return nil }
        bundleID = Self.bundleID(in: text)
        number = text.firstMatch(of: /ASN:0x[0-9a-fA-F]+-0x[0-9a-fA-F]+:?/).map { String($0.output) }
        guard bundleID != nil || number != nil else { return nil }
        let value = text.firstMatch(of: /(?i)wants-?attention\w*"?\s*=\s*"?(true|false|yes|no|1|0)\b/)
            .map { String($0.output.1).lowercased() }
        wants = value.map { ["true", "yes", "1"].contains($0) } ?? true
    }

    static func bundleID(in text: String) -> String? {
        text.firstMatch(of: /(?i)bundle-?(?:id|identifier)"?\s*=\s*"([^"]+)"/).map { String($0.output.1) }
    }
}
