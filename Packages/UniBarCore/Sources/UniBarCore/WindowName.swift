import Foundation

/// What a window is called: its title without what does not belong to it.
public enum WindowName {
    /// The name on a button of the bar. Several windows of one app cannot all have the app's name.
    public static func button(_ style: TitleStyle, app: String, title: String, windows: Int) -> String {
        guard style == .app else { return title.isEmpty ? app : title }
        let own = windows > 1 ? clean(title, app: app) : ""
        return own.isEmpty ? app : own
    }

    /// Without the app's name, unread numbers and the signs that some apps turn while they work. Empty when nothing else is left.
    public static func clean(_ title: String, app: String) -> String {
        var text = Substring(title.trimmingCharacters(in: .whitespaces))
        while let first = text.unicodeScalars.first, isSpinner(first) { text = text.dropFirst().drop(while: \.isWhitespace) }
        if let number = text.prefixMatch(of: /\(\d{1,3}\+?\)\s+/) { text = text[number.range.upperBound...] }
        for line in [" - ", " – ", " — ", " | ", " · "] {
            if let end = text.range(of: line + app, options: [.caseInsensitive, .backwards, .anchored]) { text = text[..<end.lowerBound] }
            if let start = text.range(of: app + line, options: [.caseInsensitive, .anchored]) { text = text[start.upperBound...] }
        }
        return text.compare(app, options: .caseInsensitive) == .orderedSame ? "" : text.trimmingCharacters(in: .whitespaces)
    }

    /// The title to remember, or nil when it says nothing more than the app or belongs to a private window.
    public static func remembered(_ title: String, app: String) -> String? {
        let isPrivate = ["private browsing", "incognito", "inprivate", "private window"].contains { title.range(of: $0, options: .caseInsensitive) != nil }
        let own = isPrivate ? "" : clean(title, app: app)
        return own.isEmpty ? nil : own
    }

    /// Dots, stars and braille patterns. Emoji are part of a name and stay.
    private static func isSpinner(_ sign: Unicode.Scalar) -> Bool {
        switch sign.value {
        case 0x2800...0x28FF, 0x25A0...0x25FF, 0x2722...0x274B: !sign.properties.isEmojiPresentation
        case 0x2022, 0x00B7, 0x002A: true
        default: false
        }
    }
}
