import Foundation

public enum FolderItems {
    /// Match each word against the displayed name, actual filename (including hidden extensions), or kind.
    public static func matching(_ files: [FileEntry], query: String) -> [FileEntry] {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return files }
        return files.filter { file in
            terms.allSatisfy { term in
                file.name.localizedStandardContains(term) || file.url.lastPathComponent.localizedStandardContains(term)
                    || file.kind.localizedStandardContains(term)
            }
        }
    }

    /// Keep a grid's column on vertical moves, stopping at the nearest item in a short last row.
    public static func next(_ index: Int?, count: Int, columns: Int, across: Int, down: Int) -> Int? {
        guard count > 0, columns > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return down < 0 || across < 0 ? count - 1 : 0 }
        let row = index / columns
        if down != 0 {
            guard (0...((count - 1) / columns)).contains(row + down) else { return index }
            return min(count - 1, index + down * columns)
        }
        let start = row * columns
        return min(count - 1, start + columns - 1, max(start, index + across))
    }
}
