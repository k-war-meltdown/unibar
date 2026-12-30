import AppKit
import UniBarCore

/// Clicks an icon of the hidden top bar the way macOS does, without moving the pointer. Works for every app.
@MainActor enum IconClick {
    /// The strips MenuBarAgent draws the icons in, one for each desktop.
    static func strips(_ agent: pid_t) -> [(id: CGWindowID, frame: CGRect)] {
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == agent, window[kCGWindowLayer as String] as? Int == 24,
                  let id = window[kCGWindowNumber as String] as? CGWindowID, let box = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: box), frame.width > 400 else { return nil }
            return (id, frame)
        }
    }

    /// The strip of each desktop. macOS does not tell which is which, but a panel that opens from a strip tells its desktop.
    private static var learned: [Int: CGWindowID] = [:]
    private static var currentDesktops: [Int] {
        (PrivateCalls.displayDesktops() ?? []).compactMap { ($0["Current Space"] as? [String: Any])?["ManagedSpaceID"] as? Int }
    }

    /// Notes that this window came out of this strip. True when it is on a desktop that shows now.
    static func learn(_ strip: CGWindowID, from window: CGWindowID) -> Bool {
        let desktops = PrivateCalls.desktops(showing: window)
        desktops.forEach { learned[$0] = strip }
        return !Set(desktops).isDisjoint(with: currentDesktops)
    }

    /// The strips that show this place, the one of the desktop in use first. One that belongs to another desktop comes last.
    static func strips(at place: CGRect) -> [(id: CGWindowID, frame: CGRect, agent: pid_t)] {
        guard let agent = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first?.processIdentifier else { return [] }
        let here = Set(currentDesktops.compactMap { learned[$0] }), known = Set(learned.values)
        func rank(_ id: CGWindowID) -> Int { here.contains(id) ? 0 : known.contains(id) ? 2 : 1 }
        return strips(agent).filter { $0.frame.insetBy(dx: 0, dy: -40).intersects(place) }.sorted { rank($0.id) < rank($1.id) }.map { ($0.id, $0.frame, agent) }
    }
    static func strip(at place: CGRect) -> (id: CGWindowID, frame: CGRect, agent: pid_t)? { strips(at: place).first }

    /// The strip of a desktop that does not show now. Until UniBar knows better, the older strip belongs to the older desktop.
    static func hiddenStrip(_ agent: pid_t) -> CGWindowID? {
        let ids = strips(agent).map(\.id).sorted(), here = Set(currentDesktops)
        let all = (PrivateCalls.displayDesktops() ?? []).flatMap { $0["Spaces"] as? [[String: Any]] ?? [] }.compactMap { $0["ManagedSpaceID"] as? Int }.sorted()
        if let known = learned.first(where: { all.contains($0.key) && !here.contains($0.key) && ids.contains($0.value) }) { return known.value }
        let taken = Set(here.compactMap { learned[$0] }), free = ids.filter { !taken.contains($0) }
        if !taken.isEmpty { return free.first }
        guard ids.count == all.count, ids.count > 1, let place = all.firstIndex(where: { !here.contains($0) }) else { return nil }
        return ids[place]
    }

    static func isShowing(_ window: CGWindowID) -> Bool { !Set(PrivateCalls.desktops(showing: window)).isDisjoint(with: currentDesktops) }

    static func frame(of window: CGWindowID) -> CGRect? {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]]
        return (list?.first?[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) }
    }

    nonisolated static func isOnScreen(_ window: CGWindowID) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]]
        return list?.first?[kCGWindowIsOnscreen as String] as? Bool == true
    }

    /// The panels that hang from the top bar now, on every desktop.
    @concurrent nonisolated static func pillPanels(_ agent: pid_t) async -> Set<CGWindowID> {
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(list.compactMap { window in
            guard window[kCGWindowOwnerPID as String] as? pid_t == agent, window[kCGWindowLayer as String] as? Int ?? 0 > 24 else { return nil }
            return window[kCGWindowNumber as String] as? CGWindowID
        })
    }

    /// Newly opened panels can take a few frames to acquire their desktop. Keep the full scans off the UI thread.
    @concurrent nonisolated static func newPanel(_ agent: pid_t, besides old: Set<CGWindowID>) async -> CGWindowID? {
        for delay in PanelPolling.delays {
            do { try await Task.sleep(for: delay) } catch { return nil }
            let candidates = await pillPanels(agent).subtracting(old)
            if let id = candidates.first(where: { !PrivateCalls.desktops(showing: $0).isEmpty }) { return id }
        }
        return nil
    }

    /// Clicks once. Clicking twice would switch some apps on and off again.
    static func click(_ place: CGRect, right: Bool = false, option: Bool = false) -> Bool {
        guard let strip = strip(at: place) else { return false }
        send(to: place, strip: strip.id, frame: strip.frame, agent: strip.agent, right: right, flags: option ? .maskAlternate : [])
        return true
    }

    static func send(to place: CGRect, strip: CGWindowID, frame: CGRect, agent: pid_t, right: Bool = false, flags: CGEventFlags = []) {
        let point = CGPoint(x: place.midX, y: place.midY)
        for type in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
            guard let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: right ? .right : .left) else { continue }
            event.flags = flags
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            for field in [51, 91, 92] {                 // the window the event is for
                if let field = CGEventField(rawValue: UInt32(field)) { event.setIntegerValueField(field, value: Int64(strip)) }
            }
            PrivateCalls.setWindowPlace(event, CGPoint(x: point.x - frame.minX, y: point.y - frame.minY))
            event.postToPid(agent)
        }
    }
}
