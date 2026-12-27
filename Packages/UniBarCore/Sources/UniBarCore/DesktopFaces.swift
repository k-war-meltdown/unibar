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
