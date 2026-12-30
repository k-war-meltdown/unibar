import AppKit
import ApplicationServices
import UniBarCore

struct TabStrip: Equatable, Sendable {
    let node: AXNode
    let children: [AXNode]
    let tabs: [AXNode]
    let offersPictures: Bool
    let explicitTabs: [AXNode]
}

/// Only window and tab identities live here. No tab names, URLs or page content.
@MainActor @Observable final class BrowserTabStore {
    private var pickers: [AXNode: AXNode] = [:]
    private var strips: [AXNode: TabStrip] = [:]
    @ObservationIgnored private var readers: [AXNode: Task<Void, Never>] = [:]
    @ObservationIgnored private var browsers: Set<pid_t> = []

    func total(_ windows: [WindowInfo]) -> Int? {
        BrowserTabs.total(windows.map { strips[$0.node]?.tabs.count })
    }

    func tabs(in window: WindowInfo) -> [AXNode] { strips[window.node]?.tabs ?? [] }

    func offersPictures(_ window: WindowInfo) -> Bool { strips[window.node]?.offersPictures == true }

    func picker(in window: WindowInfo) -> AXNode? { pickers[window.node] }

    func follow(_ application: NSRunningApplication) {
        guard let id = application.bundleIdentifier, let url = application.bundleURL else { return }
        let schemes = (Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        if schemes.contains(where: { ["https", "http"].contains($0.lowercased()) }) || WorkStore.browsers().contains(id) {
            let pid = application.processIdentifier
            browsers.insert(pid)
        }
    }

    func forget(_ pid: pid_t) { browsers.remove(pid) }

    func stop() {
        browsers.removeAll()
        sync([])
    }

    func sync(_ windows: [WindowInfo]) {
        let targets = windows.filter { browsers.contains($0.pid) }
        let live = Set(targets.map(\.node))
        for node in readers.keys where !live.contains(node) {
            readers.removeValue(forKey: node)?.cancel()
            strips[node] = nil
            pickers[node] = nil
        }
        for window in targets where readers[window.node] == nil {
            let node = window.node, pid = window.pid
            let firefox = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier?.hasPrefix("org.mozilla.firefox") == true
            readers[node] = Task { [weak self] in
                var attempts = 0
                var strip: TabStrip?
                while !Task.isCancelled {
                    // A request sent before Firefox creates its first window can be ignored.
                    if firefox, strip == nil, attempts < 3 {
                        attempts += 1
                        await TabReader.shared.requestInterface(pid)
                    }
                    let (result, picker) = await TabReader.shared.scan(node, cached: strip)
                    guard !Task.isCancelled else { return }
                    if self?.pickers[node] != picker { self?.pickers[node] = picker }
                    if strip != result { self?.strips[node] = result }
                    strip = result
                    // Opening a background tab need not change the window title or selection.
                    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                    let initializing = firefox && result == nil && attempts < 3
                    try? await Task.sleep(for: .seconds(front || initializing ? 1 : 5))
                }
            }
        }
    }
}

/// A slow browser must not hold up window switching or the main accessibility queue.
actor TabReader {
    static let shared = TabReader()

    func requestInterface(_ pid: pid_t) {
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    func scan(_ window: AXNode, cached: TabStrip?) -> (TabStrip?, AXNode?) {
        var picker: AXNode?
        var cache: [AXNode: BrowserTabs.Element<AXNode>] = [:]
        let deadline = ContinuousClock.now + .seconds(2)
        func read(_ node: AXNode) -> BrowserTabs.Element<AXNode>? {
            if let known = cache[node] { return known }
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return nil }
            let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTabsAttribute, kAXChildrenAttribute]
            var raw: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node.element, names as CFArray, [], &raw) == .success,
                  let values = raw as? [AnyObject], values.count == 4, let role = values[0] as? String else { return nil }
            let item = BrowserTabs.Element(role: role, subrole: values[1] as? String, tabs: (values[2] as? [AXUIElement] ?? []).map(AXNode.init),
                                           children: (values[3] as? [AXUIElement] ?? []).map(AXNode.init))
            if role == kAXButtonRole, picker == nil, title(node) == "All tabs" { picker = node }
            cache[node] = item
            return item
        }
        // Most refreshes need one request even when hundreds of tabs are open.
        if let cached, let current = read(cached.node), current.children == cached.children,
           current.tabs == cached.explicitTabs { return (cached, nil) }
        guard let result = BrowserTabs.find(in: window, read: read), let item = cache[result.strip] else { return (nil, picker) }
        var attributes: CFArray?
        if let first = result.tabs.first { AXUIElementCopyParameterizedAttributeNames(first.element, &attributes) }
        let pictures = (attributes as? [String])?.contains("AXTabThumbnail") == true
        return (TabStrip(node: result.strip, children: item.children, tabs: result.tabs, offersPictures: pictures, explicitTabs: item.tabs), nil)
    }

    func selected(_ node: AXNode) -> Bool {
        for name in [kAXValueAttribute, kAXSelectedAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(node.element, name as CFString, &value) == .success,
               let flag = value as? NSNumber { return flag.boolValue }
        }
        return false
    }

    func title(_ node: AXNode) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(node.element, name as CFString, &value) == .success,
               let title = value as? String, !title.isEmpty { return title }
        }
        return nil
    }
}

/// Read only the small preview offered by the browser. No filenames or shared disk cache.
actor TabPictures {
    static let shared = TabPictures()

    func read(_ node: AXNode) async -> CGImage? {
        for _ in 0..<12 {
            guard !Task.isCancelled else { return nil }
            var value: CFTypeRef?
            let status = AXUIElementCopyParameterizedAttributeValue(node.element, "AXTabThumbnail" as CFString, "preview" as CFString, &value)
            guard status == .success, let encoded = value as? String else { return nil }
            if !encoded.isEmpty {
                guard encoded.utf8.count < 90000, let data = Data(base64Encoded: encoded),
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        return nil
    }
}
