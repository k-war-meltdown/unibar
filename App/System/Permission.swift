import AppKit
import ApplicationServices

/// The access UniBar needs to read menus and windows. macOS 27.3 calls it "System & App Protection Override".
enum Permission {
    static var isGiven: Bool { AXIsProcessTrusted() }

    /// Puts UniBar under "Recently Requested" and opens the right page of System Settings.
    @MainActor static func ask() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
