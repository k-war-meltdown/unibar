/// The Dock settings each mode needs. Every other Dock setting stays as the user has it.
public enum DockProfile {
    public static let domain = "com.apple.dock"
    /// About eleven days. A shorter time, such as 1000 seconds, would let the Dock appear when the
    /// pointer is left resting at the edge over lunch.
    public static let never = 1_000_000.0

    public static func changes(for mode: BarMode) -> [(domain: String, key: String, value: SettingValue)] {
        switch mode {
        case .native: []
        case .unified: [(domain, "autohide", .bool(true))]
        case .enhanced: [
            (domain, "autohide", .bool(true)),
            (domain, "autohide-delay", .real(never)),          // desktops, drags, screen sharing
            (domain, "digduration-duration", .real(never)),    // pushing at the edge in full-screen apps
            (domain, "launchanim", .bool(false)),              // the bounce when an app opens
            (domain, "no-bouncing", .bool(true)),              // the bounce when an app wants attention
        ]
        }
    }
}
