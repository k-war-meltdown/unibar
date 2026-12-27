import Testing
@testable import UniBarCore

struct MenuShortcutTests {
    @Test func shortcutsFromClaudesEditMenu() {
        #expect(MenuShortcut.text(character: "Z", modifiers: 0, glyph: nil) == "⌘Z")
        #expect(MenuShortcut.text(character: "Z", modifiers: 1, glyph: nil) == "⇧⌘Z")
        #expect(MenuShortcut.text(character: "V", modifiers: 3, glyph: nil) == "⌥⇧⌘V")
        #expect(MenuShortcut.text(character: "E", modifiers: 24, glyph: nil) == "🌐E")
    }
    @Test func specialKeysAndItemsWithoutAShortcut() {
        #expect(MenuShortcut.text(character: nil, modifiers: 0, glyph: 0x17) == "⌘⌫")
        #expect(MenuShortcut.text(character: nil, modifiers: 8, glyph: 0x79) == "F11")
        #expect(MenuShortcut.text(character: "f", modifiers: 4, glyph: 0) == "⌃⌘F")
        #expect(MenuShortcut.text(character: nil, modifiers: 0, glyph: nil) == nil)
        #expect(MenuShortcut.text(character: "", modifiers: 0, glyph: 0) == nil)
    }
    @Test func keysForNativeMenuItems() {
        #expect(MenuShortcut.keyEquivalent(character: "Z", glyph: nil) == "z")
        #expect(MenuShortcut.keyEquivalent(character: nil, glyph: 0x68) == "\u{F700}")
        #expect(MenuShortcut.keyEquivalent(character: nil, glyph: 0x79) == "\u{F70E}")
        #expect(MenuShortcut.keyEquivalent(character: "", glyph: 0) == nil)
    }
}
