/// The apps that a desktop shows in the bar.
public enum DesktopFaces {
    public struct Window: Equatable, Sendable {
        public var id: Int
        public var space: Int
        public var app: String
        public init(id: Int, space: Int, app: String) { self.id = id; self.space = space; self.app = app }
    }
    public static let most = 3

    /// By desktop, each app once. Older windows come first, so an icon never moves only because its app was used.
    public static func apps(_ windows: [Window]) -> [Int: [String]] {
        Dictionary(grouping: windows, by: \.space).mapValues { list in
            var apps: [String] = []
            for window in list.sorted(by: { $0.id < $1.id }) where !apps.contains(window.app) && apps.count < most { apps.append(window.app) }
            return apps
        }
    }
}

/// A window number can be reused or move to another display without the desktop list changing.
public struct DesktopMemberships: Sendable {
    public struct Window: Equatable, Sendable {
        public let pid: Int32
        public let display: UInt32?
        public init(pid: Int32, display: UInt32? = nil) { self.pid = pid; self.display = display }
    }

    private var windows: [Int: Window]
    public private(set) var spaces: [Int: [Int]]

    public init(windows: [Int: Window] = [:], spaces: [Int: [Int]] = [:]) {
        self.windows = windows
        self.spaces = spaces.filter { windows[$0.key] != nil && !$0.value.isEmpty }
    }

    public mutating func remove(_ id: Int) { spaces[id] = nil; windows[id] = nil }

    /// Keep a result only for the owner and display that requested it. Empty lookups can be temporary.
    public mutating func reconcile(_ current: [Int: Window]) -> [Int] {
        spaces = spaces.filter { current[$0.key] == windows[$0.key] }
        windows = current
        return current.keys.filter { spaces[$0] == nil }
    }

    public mutating func record(_ results: [Int: [Int]], for requested: [Int: Window]) {
        for (id, homes) in results where requested[id] != nil && requested[id] == windows[id] {
            spaces[id] = homes.isEmpty ? nil : homes
        }
    }
}
