import Testing
@testable import UniBarCore

struct SearchRankTests {
    @Test(arguments: [("Paste", "paste", 0), ("Paste and Match Style", "pas", 1), ("Paste and Match Style", "match", 2),
                      ("Paste and Match Style", "tyl", 3), ("Paste and Match Style", "pms", 4), ("Écran", "ecr", 1)])
    func betterMatchesGetLowerNumbers(text: String, query: String, score: Int) {
        #expect(SearchRank.score(text, for: query) == score)
    }
    @Test func noMatchIsNil() {
        #expect(SearchRank.score("Paste", for: "xyz") == nil)
        #expect(SearchRank.score("Paste", for: "") == nil)
    }
}
