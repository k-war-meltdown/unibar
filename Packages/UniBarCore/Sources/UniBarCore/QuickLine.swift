import Foundation

/// An app that a line can name.
public struct LineApp: Equatable, Sendable {
    public var id: String
    public var name: String
    public var isOpen: Bool
    public init(id: String, name: String, isOpen: Bool) { self.id = id; self.name = name; self.isOpen = isOpen }
}

public enum LineStep: Equatable, Sendable { case open(LineApp), place(LineApp, SnapZone) }

/// Switches of the Mac that the search can flip.
public enum MacToggle: String, CaseIterable, Sendable { case darkMode, mute, wifi, stageManager }
/// `wants` is nil when the user only named the switch.
public struct ToggleMatch: Equatable, Sendable {
    public var toggle: MacToggle
    public var wants: Bool?
    /// The whole name was typed, and not only its start.
    public var isWhole = true
    public init(toggle: MacToggle, wants: Bool?, isWhole: Bool = true) { self.toggle = toggle; self.wants = wants; self.isWhole = isWhole }
}
public struct AppCommand: Equatable, Sendable {
    public var app: LineApp
    public var words: String
    public init(app: LineApp, words: String) { self.app = app; self.words = words }
}

/// Understands a few plain lines in the search of the launcher. What it does not understand completely is an ordinary search, never a guess.
public enum QuickLine {
    private static let zones: [([String], SnapZone)] = [
        (["top", "left"], .topLeft), (["top", "right"], .topRight), (["bottom", "left"], .bottomLeft), (["bottom", "right"], .bottomRight),
        (["left", "third"], .leftThird), (["middle", "third"], .middleThird), (["center", "third"], .middleThird), (["right", "third"], .rightThird),
        (["left"], .left), (["right"], .right), (["fill"], .fill), (["full"], .fill), (["maximize"], .fill), (["max"], .fill),
        (["center"], .center), (["centre"], .center), (["middle"], .center),
    ]
    private static let fillers: Set<String> = ["and", "then", "to", "the", "on", "at", "in", "with", "put", "move", "snap", "place", "half", "side"]
    private enum Part { case app(LineApp), zone(SnapZone) }

    private static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// "claude left safari right" or "left claude right safari". Empty unless every word has a meaning.
    public static func steps(_ text: String, apps: [LineApp]) -> [LineStep] {
        var parts: [Part] = [], rest = words(text)[...]
        while let word = rest.first {
            if let (app, count) = app(at: rest, apps) { parts.append(.app(app)); rest = rest.dropFirst(count); continue }
            if let zone = zones.first(where: { rest.starts(with: $0.0) }) { parts.append(.zone(zone.1)); rest = rest.dropFirst(zone.0.count); continue }
            guard fillers.contains(word) else { return [] }
            rest = rest.dropFirst()
        }
        guard !parts.isEmpty, parts.count.isMultiple(of: 2) else { return [] }
        var places: [(LineApp, SnapZone)] = []
        for i in stride(from: 0, to: parts.count, by: 2) {
            switch (parts[i], parts[i + 1]) {
            case (.app(let app), .zone(let zone)), (.zone(let zone), .app(let app)): places.append((app, zone))
            default: return []
            }
        }
        guard Set(places.map(\.0.id)).count == places.count else { return [] }
        return places.filter { !$0.0.isOpen }.map { .open($0.0) } + places.map { .place($0.0, $0.1) }
    }

    /// The longest name wins. A single word of a longer name is enough when only one app has it, and open apps come before closed ones.
    private static func app(at words: ArraySlice<String>, _ apps: [LineApp]) -> (LineApp, Int)? {
        let named = apps.map { (app: $0, name: Self.words($0.name)) }.filter { !$0.name.isEmpty }
        let exact = named.filter { words.starts(with: $0.name) }.max { ($0.name.count, $0.app.isOpen ? 1 : 0) < ($1.name.count, $1.app.isOpen ? 1 : 0) }
        if let exact { return (exact.app, exact.name.count) }
        guard let word = words.first, word.count >= 3, !fillers.contains(word), !zones.contains(where: { $0.0.contains(word) }) else { return nil }
        let partly = named.filter { $0.name.contains(word) }, open = partly.filter(\.app.isOpen)
        if let only = open.count == 1 ? open.first : open.isEmpty && partly.count == 1 ? partly.first : nil { return (only.app, 1) }
        return nil
    }

    /// Switches whose name starts with the text. At the end, "on" and "off" say what is wanted.
    public static func toggles(_ text: String) -> [ToggleMatch] {
        var typed = words(text)
        var wants: Bool?
        if typed.count > 1, let last = typed.last, ["on", "off"].contains(last) { wants = last == "on"; typed.removeLast() }
        let name = typed.joined()
        guard name.count >= 3 else { return [] }
        let names: [(String, MacToggle, Bool?)] = [("darkmode", .darkMode, nil), ("lightmode", .darkMode, false), ("mute", .mute, nil), ("unmute", .mute, false),
                                                   ("wifi", .wifi, nil), ("stagemanager", .stageManager, nil)]
        return names.filter { $0.0.hasPrefix(name) }.map { full, toggle, only in
            ToggleMatch(toggle: toggle, wants: only.map { wants == false ? !$0 : $0 } ?? wants, isWhole: full == name)
        }
    }

    /// "safari new window": the command of one open app.
    public static func command(_ text: String, apps: [LineApp]) -> AppCommand? {
        let typed = words(text)
        let named = apps.filter(\.isOpen).map { (app: $0, name: words($0.name)) }.filter { !$0.name.isEmpty && typed.starts(with: $0.name) }
        guard let best = named.max(by: { $0.name.count < $1.name.count }), typed.count > best.name.count else { return nil }
        return AppCommand(app: best.app, words: typed.dropFirst(best.name.count).joined(separator: " "))
    }
}

/// Commands that cannot be taken back never come from a loose match.
public enum CommandSafety {
    private static let dangerous: Set<String> = ["delete", "remove", "erase", "empty", "clear", "discard", "send", "quit", "close", "shut", "restart",
                                                 "log", "sign", "reset"]
    /// `score` is the `SearchRank`: up to 2 the text starts a word of the title.
    public static func allows(_ title: String, score: Int) -> Bool {
        score <= 2 || !title.lowercased().split(whereSeparator: { !$0.isLetter }).contains { dangerous.contains(String($0)) }
    }
}
