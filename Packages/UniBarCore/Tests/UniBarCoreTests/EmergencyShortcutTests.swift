import Carbon.HIToolbox
import Testing
import UniBarCore

struct EmergencyShortcutTests {
    private let standard = KeyCombo(keyCode: kVK_ANSI_B, modifiers: controlKey | optionKey | cmdKey)
    private let wanted = KeyCombo(keyCode: kVK_F8, modifiers: 0)

    @Test func noOrdinaryTyping() {
        for flags in [0, shiftKey] {
            #expect(!KeyCombo(keyCode: kVK_ANSI_B, modifiers: flags).isRepresentable)
            #expect(KeyCombo(keyCode: kVK_F20, modifiers: flags).isRepresentable)
        }
        #expect(standard.isRepresentable)
        #expect(!KeyCombo(keyCode: 0, modifiers: Int.min).isRepresentable)
    }

    @Test func unavailableIsExplicitAndOldChoicesAreIgnored() {
        let result = EmergencyShortcut(requested: wanted, standard: standard, previous: nil) { _ in false }
        #expect(result.active == nil)
        #expect(EmergencyShortcut(message: result.message, expecting: wanted) == result)
        #expect(EmergencyShortcut(message: result.message, expecting: standard) == nil)
        var malformed = result.message
        malformed["unavailable"] = nil
        malformed["keyCode"] = "0"
        malformed["modifiers"] = "0"
        #expect(EmergencyShortcut(message: malformed, expecting: wanted) == nil)
    }

    @Test func fallbackAndPreservation() {
        let fallback = EmergencyShortcut(requested: wanted, standard: standard, previous: nil) { $0 == standard }
        #expect(fallback.active == standard)
        #expect(EmergencyShortcut(message: fallback.message, expecting: wanted) == fallback)
        let previous = KeyCombo(keyCode: kVK_F7, modifiers: 0)
        let held = EmergencyShortcut(requested: wanted, standard: standard, previous: previous) { _ in false }
        #expect(held.active == previous)
        let retry = EmergencyShortcut(requested: wanted, standard: standard, previous: previous) { $0 == wanted }
        #expect(retry.active == wanted)
    }
}
