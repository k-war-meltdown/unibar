import Foundation

/// How well a text matches what the user typed. Lower is better, and nil means no match.
/// 0 the same, 1 starts with it, 2 a word starts with it, 3 contains it, 4 has the letters in this order.
public enum SearchRank {
    public static func score(_ text: String, for query: String) -> Int? {
        func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let text = plain(text), query = plain(query)
        guard !query.isEmpty else { return nil }
        if text == query { return 0 }
        if text.hasPrefix(query) { return 1 }
        if text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 2 }
        if text.contains(query) { return 3 }
        var rest = Substring(text)
        for letter in query {
            guard let found = rest.firstIndex(of: letter) else { return nil }
            rest = rest[rest.index(after: found)...]
        }
        return 4
    }
}
