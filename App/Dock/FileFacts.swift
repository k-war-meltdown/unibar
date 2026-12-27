import Foundation
import UniBarCore

/// Tells when the file at one path, or anything in a folder, is written, replaced or renamed. It opens nothing.
@MainActor final class SaveWatch {
    let path: String
    private let changed: @MainActor () -> Void
    private var stream: FSEventStreamRef?

    /// Events that arrive within `every` seconds are combined.
    init(_ path: String, every: TimeInterval = 0.3, changed: @escaping @MainActor () -> Void) {
        self.path = path
        self.changed = changed
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            let watch = Unmanaged<SaveWatch>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { watch.changed() }
        }
        stream = FSEventStreamCreate(nil, callback, &context, [path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), every,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    isolated deinit {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}

/// Writes the history one after the other and off the main thread.
final class HistoryFile: Sendable {
    private let url: URL
    private let queue = DispatchQueue(label: "app.unibar.history", qos: .utility)
    init(url: URL) { self.url = url }

    func load() -> WorkHistory { queue.sync { WorkHistory.load(from: url) } }
    func save(_ history: WorkHistory) { queue.async { [self] in write(history) } }
    /// For the end of UniBar, which does not wait for anything else.
    func saveNow(_ history: WorkHistory) { queue.sync { write(history) } }

    private func write(_ history: WorkHistory) {
        do { try history.save(to: url) } catch { NSLog("UniBar: the history could not be saved: %@", error.localizedDescription) }
    }
}

/// What the disk knows about a file. Drives in the network are never asked, because one that does not answer would hold everything up.
struct FileFacts: Sendable {
    struct Details: Sendable {
        var kind: String
        var size: Int?
        var modified: Date?
        var canPreview: Bool
    }

    @concurrent static func details(_ path: String) async -> Details? {
        let drives = Drive.all()
        guard Drive.of(path, in: drives)?.isLocal == true, Drive.of(real(path), in: drives)?.isLocal == true else { return nil }
        let url = URL(filePath: path, directoryHint: .inferFromPath)
        let keys: Set<URLResourceKey> = [.localizedTypeDescriptionKey, .fileSizeKey, .contentModificationDateKey, .isDirectoryKey,
                                         .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let local = values.isUbiquitousItem != true || values.ubiquitousItemDownloadingStatus == .current
        return Details(kind: values.localizedTypeDescription ?? "File", size: values.isDirectory == true ? nil : values.fileSize,
                       modified: values.contentModificationDate, canPreview: local)
    }

    /// Where the file really is. A folder can be a link to another place, and apps tell either of the two places.
    var path: String?
    var identity: String?
    /// The file the window showed before is gone, although its drive is there. So it may have a new name now.
    var isOldGone = false

    @concurrent static func read(_ path: String?, before old: String?) async -> FileFacts {
        guard let path else { return FileFacts() }
        let drives = Drive.all()
        var facts = FileFacts()
        if Drive.of(path, in: drives)?.isLocal == true {
            facts.path = real(path)
            facts.identity = identity(of: path)
        }
        if let old, old != facts.path, Drive.of(old, in: drives)?.isLocal == true { facts.isOldGone = isGone(old) }
        return facts
    }

    /// The files that cannot be opened now (deleted, moved away, or on a drive that is not connected), and those that are folders.
    @concurrent static func look(at paths: [String]) async -> (missing: Set<String>, folders: Set<String>) {
        let drives = Drive.all()
        var missing: Set<String> = [], folders: Set<String> = []
        for path in paths {
            guard let drive = Drive.of(path, in: drives) else { missing.insert(path); continue }
            var info = stat()
            guard drive.isLocal else { continue }
            if isGone(path) { missing.insert(path) } else if stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR { folders.insert(path) }
        }
        return (missing, folders)
    }

    private static func real(_ path: String) -> String { URL(filePath: path).resolvingSymlinksInPath().path(percentEncoded: false) }

    struct NewFiles: Sendable {
        var files: [ArrivedFile] = []
        /// Folders macOS does not let UniBar look into.
        var closed: [String] = []
        /// Where the folders that could be read really are.
        var open: [String] = []
    }

    /// The newest files of some folders. The first look makes macOS ask the user.
    @concurrent static func arrivals(in folders: [String]) async -> NewFiles {
        let drives = Drive.all(), keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .isDirectoryKey, .isPackageKey]
        var new = NewFiles()
        for folder in folders where Drive.of(folder, in: drives)?.isLocal == true {
            // macOS does not list a folder that is a link, so the link is followed first.
            var place = real(folder)
            if place.count > 1, place.hasSuffix("/") { place.removeLast() }
            guard Drive.of(place, in: drives)?.isLocal == true, !new.open.contains(place), !isGone(place) else { continue }
            do {
                let urls = try FileManager.default.contentsOfDirectory(at: URL(filePath: place), includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
                new.open.append(place)
                new.files += urls.compactMap { url in
                    guard let values = try? url.resourceValues(forKeys: keys), let added = values.addedToDirectoryDate else { return nil }
                    return ArrivedFile(path: "\(place)/\(url.lastPathComponent)", added: added, isFolder: values.isDirectory == true && values.isPackage != true)
                }
            } catch {
                let isRefused = (error as? CocoaError)?.code == .fileReadNoPermission
                    || [EPERM, EACCES].contains(Int32(((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0))
                if isRefused { new.closed.append(folder) } else { NSLog("UniBar: a folder could not be read: %@", error.localizedDescription) }
            }
        }
        // Only the last day can show, and only a few of those.
        new.files = Array(new.files.filter { $0.added.timeIntervalSinceNow > -86400 }.sorted { $0.added > $1.added }.prefix(60))
        return new
    }

    /// Only a clear answer counts. A folder UniBar may not look into says something else.
    private static func isGone(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) != 0 && [ENOENT, ENOTDIR].contains(errno)
    }

    private static func identity(of path: String) -> String? {
        var info = stat()
        guard stat(path, &info) == 0,
              let drive = try? URL(filePath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return nil }
        return "\(drive)-\(info.st_ino)"
    }

    private struct Drive {
        let path: String
        let isLocal: Bool

        /// macOS answers this from memory, so it never waits for a drive.
        static func all() -> [Drive] {
            var list: [statfs] = Array(repeating: .init(), count: max(0, Int(getfsstat(nil, 0, MNT_NOWAIT))) + 4)
            let count = getfsstat(&list, Int32(list.count * MemoryLayout<statfs>.stride), MNT_NOWAIT)
            return list.prefix(max(0, Int(count))).map { entry in
                let path = withUnsafeBytes(of: entry.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
                return Drive(path: path, isLocal: entry.f_flags & UInt32(MNT_LOCAL) != 0)
            }
        }

        /// Nil when the path is on a drive that is not connected.
        static func of(_ path: String, in drives: [Drive]) -> Drive? {
            let best = drives.filter { $0.path == "/" || path == $0.path || path.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
            return path.hasPrefix("/Volumes/") && best?.path == "/" ? nil : best
        }
    }
}
