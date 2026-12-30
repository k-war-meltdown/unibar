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
        let groups: Set<String> = ["AXTabGroup", "AXTabBar", "AXTabList"]
        let containers: Set<String> = ["AXWindow", "AXGroup", "AXToolbar", "AXSplitGroup", "AXScrollArea",
                                       "AXOpaqueProviderGroup", "AXList", "AXOutline", "AXRow", "AXRadioGroup"]
        func isContainer(_ item: Element<Node>) -> Bool {
            groups.contains(item.role) || containers.contains(item.role)
        }
        guard let root = read(window), isContainer(root) else { return nil }
        var queue = [(window, root)], queued: Set<Node> = [window]
        var cursor = 0, remaining = 384
        while cursor < queue.count {
            let (node, item) = queue[cursor]
            cursor += 1
            if !item.tabs.isEmpty { return (node, item.tabs) }
            let group = groups.contains(item.role) || item.subrole.map(groups.contains) == true
            var controls: [Node] = []
            var complete = true
            for child in item.children {
                // Charge unrelated leaves as well as containers. Actual tabs do not consume
                // the search budget, so a long strip still returns every tab in order.
                guard remaining > 0 else { complete = false; break }
                guard let part = read(child) else {
                    remaining -= 1
                    complete = false
                    continue
                }
                if part.subrole == "AXTabButton" || part.role == "AXTab" || part.role == "AXTabButton"
                    || (group && part.role == "AXRadioButton") {
                    controls.append(child)
                } else {
                    remaining -= 1
                    guard isContainer(part) else { continue }
                    if !part.tabs.isEmpty { return (child, part.tabs) }
                    if queue.count < 96, queued.insert(child).inserted { queue.append((child, part)) }
                }
            }
            // An unreadable sibling may itself be a tab. Keep looking in other
            // containers, but never report this strip as a complete count.
            if complete, !controls.isEmpty { return (node, controls) }
        }
        return nil
    }

    /// On hover every tab gets a card, including browsers without their own thumbnails.
    public static func showGallery(count: Int, hover: Bool, hasPictures: Bool) -> Bool {
        count > 1 && (hover || hasPictures)
    }

    public static func total(_ counts: [Int?]) -> Int? {
        guard !counts.isEmpty, counts.allSatisfy({ ($0 ?? 0) > 0 }) else { return nil }
        return counts.compactMap { $0 }.reduce(0, +)
    }

    public static func label(_ count: Int) -> String { count == 1 ? "1 tab" : "\(count) tabs" }
    public static func badge(_ count: Int) -> String { count > 99 ? "99+" : String(count) }
}
