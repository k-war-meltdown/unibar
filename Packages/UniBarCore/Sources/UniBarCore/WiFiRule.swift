/// What a click on a network does, and which networks the list shows.
public enum WiFiRule {
    public enum Press: Equatable, Sendable { case join, settings }

    /// macOS keeps the saved passwords to itself. Without the password it refuses an app that joins a protected network, also a known one.
    public static func press(isOpen: Bool, isKnown: Bool, isCurrent: Bool) -> Press { isOpen && !isCurrent ? .join : .settings }

    /// The network in use comes first. A search can miss it.
    public static func order(_ names: [String], current: String?) -> [String] { (current.map { [$0] } ?? []) + names.filter { $0 != current } }

    /// How many seconds to wait before the next search, or nil when no other one is needed. `found` is nil for a search that failed.
    /// macOS makes one real search in 10 seconds and gives its last result again until then. That one is empty after Wi-Fi was off,
    /// so UniBar has to ask for longer than that.
    public static func pause(found: Int?, tries: Int, isOn: Bool) -> Double? {
        let pauses = [1.0, 2, 3, 3, 3]
        return isOn && (found ?? 0) == 0 && pauses.indices.contains(tries - 1) ? pauses[tries - 1] : nil
    }
}
