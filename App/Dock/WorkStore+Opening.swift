import AppKit
import UniBarCore

extension WorkStore {
    func icon(of window: OtherWindow) -> NSImage {
        let pid = owners[window.id] ?? windows.windows.first { Int($0.id) == window.id }?.pid
            ?? window.appID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier }
        return pid.map { AppFaces.face($0).icon } ?? NSWorkspace.shared.icon(for: .application)
    }

    /// Opens a file in the app that used it last, or goes to the window that shows it. Returns what went wrong.
    func open(_ path: String, app: String?) async -> String? {
        if let window = others.first(where: { $0.file == path }) { return await go(to: window) }
        let url = URL(filePath: path), workspace = NSWorkspace.shared
        guard let place = app.flatMap({ workspace.urlForApplication(withBundleIdentifier: $0) }) ?? workspace.urlForApplication(toOpen: url) else {
            return "No app on this Mac opens “\(url.lastPathComponent)”."
        }
        return await open(url, with: place)
    }

    func open(_ url: URL, with app: URL) async -> String? {
        UserChoice.made()
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        do {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: setup)
            return nil
        } catch { return "“\(url.lastPathComponent)” could not be opened. \(error.localizedDescription)" }
    }

    /// Opens the app of a window that is closed, or brings it forward.
    func reopen(_ window: ClosedWindow) async -> String? {
        UserChoice.made()
        guard let place = NSWorkspace.shared.urlForApplication(withBundleIdentifier: window.app) else { return "\(window.name) is no longer on this Mac." }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        do {
            _ = try await NSWorkspace.shared.openApplication(at: place, configuration: setup)
            return nil
        } catch { return "\(window.name) could not be opened. \(error.localizedDescription)" }
    }

    /// Goes to the desktop of a window and brings the window forward. Returns what went wrong.
    func go(to window: OtherWindow, onSelectedDesktop: Bool = false) async -> String? {
        // A window assigned to every desktop can also be here. An explicit desktop choice takes precedence.
        if !onSelectedDesktop, let here = windows.windows.first(where: { Int($0.id) == window.id }) { windows.focus(here); return nil }
        UserChoice.made()
        let mine = UserChoice.count, id = CGWindowID(window.id)
        let pid = owners[window.id] ?? windows.windows.first { $0.id == id }?.pid
        let arrival = await desktops.go(toSpace: window.place.space, on: window.place.display)
        var found = windows.windows.first { $0.id == id }
        if arrival == .arrived || arrival == .alreadyThere {
            // The app tells about its windows a moment after the desktop shows, and more slowly on the first visit.
            for _ in 0..<20 where found == nil && mine == UserChoice.count {
                try? await Task.sleep(for: .milliseconds(100))
                found = windows.windows.first { $0.id == id }
            }
        }
        guard mine == UserChoice.count else { return nil }
        switch arrival.next(windowFound: found != nil) {
        case .focus: if let found { windows.focus(found) }
        case .bringAppForward: if let pid { _ = await AXClient.shared.bringForward(pid) }
        case .explain(let reason): return reason
        case .nothing: break
        }
        return nil
    }
}
