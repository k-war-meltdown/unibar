/// Apps on another disk. After the login their disk can come minutes later, and until then macOS has only a stand-in icon.
public enum DiskRule {
    /// Seconds between two looks at an app whose icon or place is not there yet. A disk that comes later is noticed by itself.
    public static let waits = [0.5, 2, 5, 10, 20]

    public static func isExternal(_ path: String) -> Bool { path.hasPrefix("/Volumes/") }
    public static func isOn(_ path: String, disk: String) -> Bool { path == disk || path.hasPrefix(disk.hasSuffix("/") ? disk : disk + "/") }

    /// Only a real icon of an app that is there is worth keeping.
    public static func mayKeep(isStandIn: Bool, isThere: Bool) -> Bool { !isStandIn && isThere }

    /// A pinned app whose disk is away keeps its place. One that was deleted from a disk that is there goes.
    public static func shows(isPinned: Bool, isThere: Bool, known: String?) -> Bool {
        isThere || isPinned && known.map(isExternal) == true
    }
}
