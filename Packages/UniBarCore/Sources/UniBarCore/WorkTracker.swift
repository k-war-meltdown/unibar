import Foundation

/// A file as a window shows it.
public struct SeenFile: Equatable, Sendable {
    public var path: String
    public var app: String
    public var identity: String?
    public init(path: String, app: String, identity: String?) { self.path = path; self.app = app; self.identity = identity }
}

/// What an app says about one of its windows. No answer is not the same as no file.
public enum WindowAnswer: Equatable, Sendable { case file(SeenFile), noFile, noAnswer }

/// One stretch of time with one file in front.
public struct WorkSpan: Equatable, Sendable {
    public var file: SeenFile
    public var start: Date
    public var end: Date
    public init(_ file: SeenFile, _ start: Date, _ end: Date) { self.file = file; self.start = start; self.end = end }
}

/// Measures how long each file is in front. It only counts; asking the apps and the disk is somebody else's job.
public struct WorkTracker: Sendable {
    /// A use whose window is no longer in front. The app is asked once more before it counts.
    public struct Leaving: Equatable, Sendable {
        public let window: Int
        public let file: SeenFile
        let start: Date, confirmed: Date, left: Date

        /// Two files can have the same title, so a change may show only now. Then the first one ends where it was last seen.
        public func end(_ answer: WindowAnswer) -> [WorkSpan] {
            switch answer {
            case .noAnswer: return [WorkSpan(file, start, left)]
            case .noFile: return [WorkSpan(file, start, confirmed)]
            case .file(let last) where last.path == file.path:
                var file = file
                file.identity = last.identity ?? file.identity
                return [WorkSpan(file, start, left)]
            case .file(let last): return [WorkSpan(file, start, confirmed), WorkSpan(last, confirmed, left)]
            }
        }
    }
    private struct Use { var file: SeenFile; let start: Date; var confirmed: Date }

    public private(set) var window: Int?
    /// When the window came to the front, or when its last file ended.
    private var since = Date.distantPast
    /// Whether the app has told what the window shows since it came to the front.
    private var wasRead = false
    private var use: Use?

    public init() {}

    /// The file in front.
    public var path: String? { use?.file.path }

    /// Another window is in front, or none.
    public mutating func activate(_ new: Int?, at now: Date) -> Leaving? {
        guard new != window else { return nil }
        let left = use.flatMap { use in window.map { Leaving(window: $0, file: use.file, start: use.start, confirmed: use.confirmed, left: now) } }
        (window, since, wasRead, use) = (new, now, false, nil)
        return left
    }

    /// The app has told what a window shows. Returns the uses that ended with that.
    public mutating func read(_ id: Int, _ answer: WindowAnswer, hasNewTitle: Bool, at now: Date) -> [WorkSpan] {
        guard id == window, answer != .noAnswer else { return [] }
        var file: SeenFile?
        if case .file(let seen) = answer { file = seen }
        if let old = use?.file, let file, old.path == file.path {
            use?.confirmed = now
            use?.file.identity = file.identity ?? old.identity
            return []
        }
        let isFirst = !wasRead
        wasRead = true
        var done: [WorkSpan] = []
        if let use {
            // A new title says when the file changed. Without one, the first file ends where it was last seen.
            since = hasNewTitle ? now : use.confirmed
            done = [WorkSpan(use.file, use.start, since)]
        } else if !isFirst { since = now }           // the window showed something else until now
        use = file.map { Use(file: $0, start: since, confirmed: now) }
        return done
    }

    /// Many apps write a new file when they save, so the file in front gets a new number on the disk.
    public mutating func saved(_ path: String, identity: String?) {
        guard let identity, use?.file.path == path else { return }
        use?.file.identity = identity
    }

    /// The screen is locked, or UniBar quits.
    public mutating func stop(at now: Date) -> [WorkSpan] {
        let done = use.map { [WorkSpan($0.file, $0.start, now)] } ?? []
        (window, wasRead, use) = (nil, false, nil)
        return done
    }
}
