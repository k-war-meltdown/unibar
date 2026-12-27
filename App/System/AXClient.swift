import ApplicationServices
import Foundation

/// One element of another app's interface. macOS allows it to be used from any thread.
struct AXNode: @unchecked Sendable, Hashable {
    let element: AXUIElement
    static func == (a: AXNode, b: AXNode) -> Bool { CFEqual(a.element, b.element) }
    func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
}

/// One line of a menu, exactly as the app reports it.
struct AXMenuLine: Sendable, Equatable {
    var node: AXNode
    var title: String
    var isEnabled: Bool
    var mark: String?
    var character: String?
    var modifiers: Int
    var glyph: Int?
    var submenu: AXNode?
    var isAlternate: Bool
    var isSeparator: Bool { title.isEmpty && submenu == nil && !isEnabled }
}

/// Everything UniBar reads from other apps goes through here, off the main thread, so a frozen app cannot freeze the bar.
actor AXClient {
    static let shared = AXClient()
    private let queue = DispatchSerialQueue(label: "app.unibar.accessibility", qos: .userInteractive)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// The limit counts for every request of UniBar, so a frozen app costs half a second and not many.
    init() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5) }

    func app(_ pid: pid_t) -> AXNode {
        AXNode(element: AXUIElementCreateApplication(pid))
    }

    func child(_ node: AXNode, _ attribute: String) -> AXNode? {
        guard let value = copy(node, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return AXNode(element: value as! AXUIElement)
    }

    func children(_ node: AXNode) -> [AXNode] {
        (copy(node, kAXChildrenAttribute) as? [AXUIElement] ?? []).map(AXNode.init)
    }

    func text(_ node: AXNode, _ attribute: String) -> String? { copy(node, attribute) as? String }

    /// An app that shows a dialog answers late although it did what was asked. Pressing again would run the command twice.
    func press(_ node: AXNode) -> Bool {
        let result = AXUIElementPerformAction(node.element, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    /// Reads one menu with a single request per line, which is much faster than one request per value.
    func lines(ofMenu menu: AXNode) -> [AXMenuLine] {
        let names = [kAXTitleAttribute, kAXEnabledAttribute, kAXMenuItemMarkCharAttribute, kAXMenuItemCmdCharAttribute,
                     kAXMenuItemCmdModifiersAttribute, kAXMenuItemCmdGlyphAttribute, kAXChildrenAttribute]
        var isStuck = false, previous: AXMenuLine?
        return children(menu).compactMap { line in
            if isStuck { return nil }
            var raw: CFArray?
            isStuck = .cannotComplete == AXUIElementCopyMultipleAttributeValues(line.element, names as CFArray, AXCopyMultipleAttributeOptions(), &raw)
            let values = raw as? [AnyObject] ?? []
            func value(_ i: Int) -> AnyObject? { values.indices.contains(i) ? values[i] : nil }
            var new = AXMenuLine(node: line, title: value(0) as? String ?? "", isEnabled: value(1) as? Bool ?? false,
                              mark: value(2) as? String, character: value(3) as? String, modifiers: value(4) as? Int ?? 0,
                              glyph: value(5) as? Int, submenu: (value(6) as? [AXUIElement])?.first.map(AXNode.init),
                              isAlternate: false)
            // macOS also names a "main item" for ordinary lines, so that cannot be used. An Option variant follows its
            // main line and has the same key, with Option added or removed.
            if let previous, !previous.isSeparator, !new.title.isEmpty, new.character?.lowercased() == previous.character?.lowercased(),
               new.glyph == previous.glyph {
                let change = (new.modifiers ^ previous.modifiers) & 7
                // Force Quit in the Apple menu is the one well-known variant with Shift.
                new.isAlternate = change == 2 || change == 1 && ["\u{1b}", "⎋"].contains(new.character)
            }
            previous = new.isAlternate ? previous : new
            return new
        }
    }

    func copy(_ node: AXNode, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node.element, attribute as CFString, &value) == .success ? value : nil
    }
}
