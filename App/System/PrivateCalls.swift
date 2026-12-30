import ApplicationServices
import Foundation

/// The only place for macOS calls Apple does not document. Each one is looked up while running and may be missing:
/// then only the feature that needs it turns off. Most only read; the last ones say what they change.
enum PrivateCalls {
    private static func find<F>(_ name: String, _ type: F.Type) -> F? {
        dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) }
    }

    /// The window number of an Accessibility window, to match it with its picture.
    static func windowID(of window: AXUIElement) -> CGWindowID? {
        typealias Call = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
        guard let call = find("_AXUIElementGetWindow", Call.self) else { return nil }
        var id = CGWindowID(0)
        return call(window, &id) == .success ? id : nil
    }

    /// The app a helper process belongs to, for example the browser of a process that plays its sound.
    static func responsible(for pid: pid_t) -> pid_t? {
        typealias Call = @convention(c) (pid_t) -> pid_t
        guard let owner = find("responsibility_get_pid_responsible_for_pid", Call.self)?(pid), owner > 0, owner != pid else { return nil }
        return owner
    }

    /// The desktops of every display, in Mission Control order.
    static func displayDesktops() -> [[String: Any]]? {
        typealias Connection = @convention(c) () -> Int32
        typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let connection = find("CGSMainConnectionID", Connection.self),
              let copy = find("CGSCopyManagedDisplaySpaces", Copy.self) else { return nil }
        return copy(connection())?.takeRetainedValue() as? [[String: Any]]
    }

    /// The whole window in its real size, also while Stage Manager shows it small. Needs Screen Recording.
    static func picture(of window: CGWindowID, sharp: Bool = false) -> CGImage? {
        typealias Connection = @convention(c) () -> Int32
        typealias Capture = @convention(c) (Int32, UnsafeMutablePointer<CGWindowID>, UInt32, UInt32) -> Unmanaged<CFArray>?
        guard let connection = find("CGSMainConnectionID", Connection.self), let capture = find("CGSHWCaptureWindowList", Capture.self) else { return nil }
        var id = window
        // One pixel for each point (bit 9) or for each pixel of the display (bit 8), and in full size also when Stage Manager has shrunk the window (bit 19).
        let pictures = capture(connection(), &id, 1, (sharp ? 1 << 8 : 1 << 9) | 1 << 19)?.takeRetainedValue() as? [AnyObject]
        guard let first = pictures?.first, CFGetTypeID(first) == CGImage.typeID else { return nil }
        return (first as! CGImage)
    }

    private typealias ConnectionID = @convention(c) () -> Int32
    private typealias SpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    private static let mainConnection = find("CGSMainConnectionID", ConnectionID.self)
    private static let spacesForWindows = find("CGSCopySpacesForWindows", SpacesForWindows.self)

    /// The desktops (by their ManagedSpaceID) that show this window.
    static func desktops(showing window: CGWindowID) -> [Int] {
        guard let connection = mainConnection, let copy = spacesForWindows else { return [] }
        return copy(connection(), 7, [window] as CFArray)?.takeRetainedValue() as? [Int] ?? []      // 7 means every kind of desktop
    }

    /// Used by `TopBarHider` and `TopBarTest` only. 0 makes the top bar invisible and 1 shows it again.
    /// Clicks go through an invisible bar to what is behind it.
    /// Window Server undoes this by itself when UniBar ends.
    static func setTopBarAlpha(_ alpha: Float) -> Bool {
        typealias Connection = @convention(c) () -> Int32
        typealias SetAlpha = @convention(c) (Int32, Double, Double, Float) -> Int32
        guard let connection = find("CGSMainConnectionID", Connection.self),
              let call = find("SLSSetMenuBarInsetAndAlpha", SetAlpha.self) else { return false }
        return call(connection(), 0, 1, alpha) == 0
    }

    /// Keeps the real top bar on the screen although it hides by itself, or lets it hide again. Used by `TopBarReveal` only.
    @discardableResult static func setTopBarShown(_ isShown: Bool) -> Bool {
        typealias Connection = @convention(c) () -> Int32
        typealias Show = @convention(c) (Int32, UInt32, Bool) -> Int32
        guard let connection = find("CGSMainConnectionID", Connection.self),
              let call = find("SLSSetMenuBarVisibilityOverrideOnDisplay", Show.self) else { return false }
        return call(connection(), 0, isShown) == 0
    }

    /// Sets the place inside a window that a mouse event is for.
    static func setWindowPlace(_ event: CGEvent, _ point: CGPoint) {
        typealias Call = @convention(c) (CGEvent, CGPoint) -> Void
        find("CGEventSetWindowLocation", Call.self)?(event, point)
    }
}
