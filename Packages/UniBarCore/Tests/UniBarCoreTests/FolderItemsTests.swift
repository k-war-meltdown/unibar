import Foundation
import Testing
@testable import UniBarCore

struct FolderItemsTests {
    @Test func searchUsesNamesExtensionsAndKindsInExistingOrder() {
        let files = ["Café 2", "Receipt", "Café 1"].map {
            FileEntry(url: URL(filePath: "/tmp/\($0).pdf"), name: $0, added: .now, kind: "Document", isFolder: false)
        }
        #expect(FolderItems.matching(files, query: "  CAFE  .pdf doc ").map(\.name) == ["Café 2", "Café 1"])
        #expect(FolderItems.matching(files, query: "   ") == files)
        #expect(FolderItems.matching(files, query: "receipt png").isEmpty)
    }

    @Test func arrowsRespectEdgesAndPartialRows() {
        func move(_ from: Int?, _ x: Int, _ y: Int) -> Int? {
            FolderItems.next(from, count: 6, columns: 4, across: x, down: y)
        }
        #expect(move(nil, 0, -1) == 5)
        #expect(move(nil, 0, 1) == 0)
        #expect(move(3, 1, 0) == 3)
        #expect(move(4, -1, 0) == 4)
        #expect(move(3, 0, 1) == 5)
        #expect(move(4, 0, 1) == 4)
        #expect(move(5, 0, -1) == 1)
        #expect(FolderItems.next(nil, count: 0, columns: 1, across: 0, down: 1) == nil)
        #expect(FolderItems.next(2, count: 6, columns: 1, across: 0, down: 1) == 3)
    }
}
