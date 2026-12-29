/// Inspect browser controls only. Page content may contain unrelated tab groups.
public enum BrowserTabs {
    public struct Element<Node> {
        let role: String
        let subrole: String?
        public let tabs: [Node]
        public let children: [Node]

        public init(role: String, subrole: String? = nil, tabs: [Node] = [], children: [Node] = []) {
            self.role = role
            self.subrole = subrole
            self.tabs = tabs
            self.children = children
        }
    }

    /// Bound the search for the strip independently of how many tabs it holds.
    public static func find<Node: Hashable>(in window: Node, read: (Node) -> Element<Node>?) -> (strip: Node, tabs: [Node])? {
        var queue = [window], visited = Set<Node>()
        let containers: Set<String> = ["AXWindow", "AXGroup", "AXToolbar", "AXSplitGroup", "AXScrollArea",
                                       "AXTabGroup", "AXTabBar", "AXOpaqueProviderGroup", "AXList", "AXOutline", "AXRow"]
        while let node = queue.first, visited.count < 96 {
            queue.removeFirst()
            guard visited.insert(node).inserted, let item = read(node), containers.contains(item.role) else { continue }
            if !item.tabs.isEmpty { return (node, item.tabs) }
            let group = item.role == "AXTabGroup" || item.role == "AXTabBar"
            var controls: [Node] = []
            for child in item.children {
                guard let part = read(child) else { return nil }
                if part.subrole == "AXTabButton" || part.role == "AXTab" || (group && part.role == "AXRadioButton") {
                    controls.append(child)
                } else if containers.contains(part.role), queue.count < 96 {
                    queue.append(child)
                }
            }
            if !controls.isEmpty { return (node, controls) }
        }
        return nil
    }

    public static func total(_ counts: [Int?]) -> Int? {
        guard !counts.isEmpty, counts.allSatisfy({ ($0 ?? 0) > 0 }) else { return nil }
        return counts.compactMap { $0 }.reduce(0, +)
    }

    public static func label(_ count: Int) -> String { count == 1 ? "1 tab" : "\(count) tabs" }
    public static func badge(_ count: Int) -> String { count > 99 ? "99+" : String(count) }
}
