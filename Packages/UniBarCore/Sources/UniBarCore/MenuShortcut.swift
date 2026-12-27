/// Turns the four values macOS gives for a menu shortcut into text such as "⌥⇧⌘V".
public enum MenuShortcut {
    private static let glyphs: [Int: String] = [
        0x02: "⇥", 0x03: "⇤", 0x04: "⌤", 0x09: "Space", 0x0A: "⌦", 0x0B: "↩", 0x17: "⌫", 0x1B: "⎋", 0x1C: "⌧",
        0x62: "⇞", 0x64: "←", 0x65: "→", 0x66: "↖", 0x67: "?⃝", 0x68: "↑", 0x69: "↘", 0x6A: "↓", 0x6B: "⇟", 0x8C: "⏏",
        0x87: "F13", 0x88: "F14", 0x89: "F15", 0x8F: "F16", 0x90: "F17", 0x91: "F18", 0x92: "F19",
    ]

    public static func text(character: String?, modifiers: Int, glyph: Int?) -> String? {
        var key: String?
        if let glyph, (0x6F...0x7A).contains(glyph) { key = "F\(glyph - 0x6E)" }
        else if let glyph, let symbol = glyphs[glyph] { key = symbol }
        else if let character, !character.isEmpty { key = character == " " ? "Space" : character.uppercased() }
        guard let key else { return nil }
        var text = ""
        if modifiers & 16 != 0 { text += "🌐" }     // not in Apple's header: check it with Edit > Emoji & Symbols
        if modifiers & 4 != 0 { text += "⌃" }
        if modifiers & 2 != 0 { text += "⌥" }
        if modifiers & 1 != 0 { text += "⇧" }
        if modifiers & 8 == 0 { text += "⌘" }      // 8 means "no Command key"
        return text + key
    }
}

extension MenuShortcut {
    /// The same key as the character `NSMenuItem.keyEquivalent` expects.
    public static func keyEquivalent(character: String?, glyph: Int?) -> String? {
        let special: [Int: UInt32] = [
            0x02: 0x09, 0x04: 0x03, 0x09: 0x20, 0x0A: 0xF728, 0x0B: 0x0D, 0x17: 0x08, 0x1B: 0x1B,
            0x62: 0xF72C, 0x64: 0xF702, 0x65: 0xF703, 0x66: 0xF729, 0x68: 0xF700, 0x69: 0xF72B, 0x6A: 0xF701, 0x6B: 0xF72D,
        ]
        if let glyph, (0x6F...0x7A).contains(glyph) { return Unicode.Scalar(UInt32(0xF704 + glyph - 0x6F)).map(String.init) }
        if let glyph, let code = special[glyph] { return Unicode.Scalar(code).map(String.init) }
        guard let character, !character.isEmpty else { return nil }
        return character.lowercased()
    }
}
