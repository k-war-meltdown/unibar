import AppKit
import CoreGraphics

/// Presses keys for the user. Only for media keys and the user's own Mission Control shortcuts.
enum KeyPoster {
    /// 16 play or pause, 17 next, 18 previous, 2 brighter, 3 darker.
    @MainActor static func media(_ key: Int) {
        for state in [0xA, 0xB] {      // down, then up
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: key << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    static func shortcut(keyCode: CGKeyCode, flags: CGEventFlags) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }
}
