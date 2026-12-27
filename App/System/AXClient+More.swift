import AppKit
import ApplicationServices

/// One window as its app describes it. Coordinates have their origin at the top left of the main display.
struct AXWindowInfo: Sendable, Equatable {
    var node: AXNode
    var id: CGWindowID?
    var title: String
    var frame: CGRect
    var isMinimized: Bool
    var isFullScreen: Bool
    var isStandard: Bool
}

enum AXDocument: Sendable { case address(String), none, noAnswer }

struct DockTile: Sendable {
    var node: AXNode
    var url: URL?
    var title: String
    var badge: String?
    var progress: Double?
}

struct MacIcon: Sendable {
    var node: AXNode
    var identifier: String
    var title: String
    var frame: CGRect
}

/// An observer can be handed between threads: macOS protects it itself.
struct ObserverBox: @unchecked Sendable { let observer: AXObserver; let context: UnsafeMutableRawPointer }

extension AXClient {
    func flag(_ node: AXNode, _ attribute: String) -> Bool { copy(node, attribute) as? Bool ?? false }

    func number(_ node: AXNode, _ attribute: String) -> Int? { copy(node, attribute) as? Int }

    /// Several values with one request, which is much cheaper than one request for each. Missing ones are nil.
    func values(_ node: AXNode, _ names: [String]) -> [AnyObject?]? {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(node.element, names as CFArray, AXCopyMultipleAttributeOptions(), &raw) == .success,
              let values = raw as? [AnyObject], values.count == names.count else { return nil }
        return values.map { CFGetTypeID($0) == AXValueGetTypeID() && AXValueGetType($0 as! AXValue) == .axError ? nil : $0 }
    }

    @discardableResult func setFlag(_ node: AXNode, _ attribute: String, _ value: Bool) -> Bool {
        AXUIElementSetAttributeValue(node.element, attribute as CFString, value as CFBoolean) == .success
    }

    @discardableResult func perform(_ node: AXNode, _ action: String) -> Bool {
        [.success, .cannotComplete].contains(AXUIElementPerformAction(node.element, action as CFString))
    }

    func actions(_ node: AXNode) -> [String] {
        var names: CFArray?
        AXUIElementCopyActionNames(node.element, &names)
        return names as? [String] ?? []
    }

    func frame(_ node: AXNode) -> CGRect? {
        guard let p = copy(node, kAXPositionAttribute), let s = copy(node, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    func canSet(_ node: AXNode, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(node.element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    func move(_ node: AXNode, to point: CGPoint) {
        var point = point
        if let value = AXValueCreate(.cgPoint, &point) { AXUIElementSetAttributeValue(node.element, kAXPositionAttribute as CFString, value) }
    }

    /// Size, position, size: many apps limit the first size by where the window was.
    func setFrame(_ node: AXNode, _ frame: CGRect) {
        var size = frame.size
        guard let value = AXValueCreate(.cgSize, &size) else { return }
        AXUIElementSetAttributeValue(node.element, kAXSizeAttribute as CFString, value)
        move(node, to: frame.origin)
        AXUIElementSetAttributeValue(node.element, kAXSizeAttribute as CFString, value)
    }

    func window(_ node: AXNode) -> AXWindowInfo? {
        let subrole = text(node, kAXSubroleAttribute)
        guard subrole == kAXStandardWindowSubrole || subrole == kAXDialogSubrole, let frame = frame(node) else { return nil }
        return AXWindowInfo(node: node, id: PrivateCalls.windowID(of: node.element), title: text(node, kAXTitleAttribute) ?? "",
                            frame: frame, isMinimized: flag(node, kAXMinimizedAttribute), isFullScreen: flag(node, "AXFullScreen"),
                            isStandard: subrole == kAXStandardWindowSubrole)
    }

    func windows(_ pid: pid_t) -> [AXWindowInfo] {
        (copy(app(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []).compactMap { window(AXNode(element: $0)) }
    }

    func focusedWindow(_ pid: pid_t) -> AXWindowInfo? { child(app(pid), kAXFocusedWindowAttribute).flatMap(window) }

    /// The panel or popover that shows at this point, for apps that leave it out of their window list.
    func panel(at point: CGPoint, of pid: pid_t) -> AXNode? {
        var found: AXUIElement?
        guard AXUIElementCopyElementAtPosition(AXUIElementCreateApplication(pid), Float(point.x), Float(point.y), &found) == .success, var node = found.map(AXNode.init)
        else { return nil }
        for _ in 0..<25 {
            let role = text(node, kAXRoleAttribute)
            if role == kAXWindowRole || role == kAXPopoverRole || role == kAXMenuRole { return node }
            guard let parent = child(node, kAXParentAttribute) else { return node }
            node = parent
        }
        return nil
    }

    /// The address of the file a window shows, for apps that tell it. A busy or closed app gives no answer, which is not the same as no file.
    func document(_ window: AXNode) -> AXDocument {
        var value: CFTypeRef?
        switch AXUIElementCopyAttributeValue(window.element, kAXDocumentAttribute as CFString, &value) {
        case .success:
            guard let text = value as? String ?? (value as? URL)?.absoluteString, !text.isEmpty else { return .none }
            return .address(text.hasPrefix("/") ? URL(filePath: text).absoluteString : text)
        case .noValue, .attributeUnsupported: return .none
        default: return .noAnswer
        }
    }

    func bringForward(_ pid: pid_t) -> Bool { setFlag(app(pid), kAXFrontmostAttribute, true) }

    func close(_ window: AXNode) { if let button = child(window, kAXCloseButtonAttribute) { _ = press(button) } }

    /// macOS's own icons, read from the process that draws the top bar.
    func macIcons(_ pid: pid_t) -> [MacIcon] {
        var found: [MacIcon] = []
        func walk(_ node: AXNode, _ depth: Int) {
            let role = text(node, kAXRoleAttribute)
            if role == kAXMenuBarItemRole || role == kAXButtonRole || role == kAXCheckBoxRole {
                found.append(MacIcon(node: node, identifier: text(node, kAXIdentifierAttribute) ?? "",
                                     title: [kAXTitleAttribute, kAXDescriptionAttribute].compactMap { text(node, $0) }.first { !$0.isEmpty } ?? "",
                                     frame: frame(node) ?? .zero))
            } else if depth < 4 { children(node).forEach { walk($0, depth + 1) } }
        }
        let root = app(pid)
        if let extras = child(root, kAXExtrasMenuBarAttribute) { walk(extras, 0) }
        if found.isEmpty { walk(root, 0) }
        return found
    }

    func dockTiles(_ pid: pid_t) -> [DockTile] {
        guard let list = children(app(pid)).first else { return [] }
        return children(list).compactMap { tile in
            guard let found = values(tile, [kAXURLAttribute, kAXTitleAttribute, "AXStatusLabel", "AXProgressValue"]) else { return nil }
            return DockTile(node: tile, url: found[0] as? URL, title: found[1] as? String ?? "", badge: found[2] as? String, progress: found[3] as? Double)
        }
    }

    func subscribe(_ box: ObserverBox, to nodes: [AXNode], _ names: [String]) {
        for node in nodes { for name in names { AXObserverAddNotification(box.observer, node.element, name as CFString, box.context) } }
    }
}

extension AXClient {
    /// Stops at the first request the app does not answer, so a busy app holds up the others only once. False means: ask again later.
    func subscribe(_ box: ObserverBox, toAll names: [String], of node: AXNode) -> Bool {
        !names.contains { AXObserverAddNotification(box.observer, node.element, $0 as CFString, box.context) == .cannotComplete }
    }
}

/// Tells one app's changes to UniBar as they happen, so nothing has to be asked again and again.
@MainActor final class AXWatch {
    private var box: ObserverBox?
    private let handler: (String, AXNode) -> Void

    init(pid: pid_t, handler: @escaping (String, AXNode) -> Void) {
        self.handler = handler
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, element, name, info in
            guard let info else { return }
            let node = AXNode(element: element), text = name as String
            MainActor.assumeIsolated { Unmanaged<AXWatch>.fromOpaque(info).takeUnretainedValue().handler(text, node) }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        box = ObserverBox(observer: observer, context: Unmanaged.passUnretained(self).toOpaque())
    }

    func add(_ nodes: [AXNode], _ names: [String]) {
        guard let box else { return }
        Task { await AXClient.shared.subscribe(box, to: nodes, names) }
    }

    private var isListening = false
    /// Everything that happens to the windows of this app. Can be called again: it asks only while the app has not answered yet.
    func listenToWindows(of pid: pid_t) {
        guard let box, !isListening else { return }
        isListening = true
        Task {
            let names = [kAXWindowCreatedNotification, kAXMovedNotification, kAXResizedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification]
            isListening = await AXClient.shared.subscribe(box, toAll: names, of: AXClient.shared.app(pid))
        }
    }

    /// Call before letting go of the object.
    func stop() {
        if let box { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(box.observer), .commonModes) }
        box = nil
    }
}
