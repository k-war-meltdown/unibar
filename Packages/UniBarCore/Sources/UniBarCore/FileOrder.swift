import Foundation

public struct FileEntry: Equatable, Sendable, Identifiable {
    public var url: URL
    public var name: String
    public var added: Date
    public var kind: String
    public var isFolder: Bool
    public var id: URL { url }
    public init(url: URL, name: String, added: Date, kind: String, isFolder: Bool) {
        self.url = url; self.name = name; self.added = added; self.kind = kind; self.isFolder = isFolder
    }
}

public enum FileOrder: String, CaseIterable, Codable, Sendable {
    case added, name, kind
    public func sort(_ files: [FileEntry]) -> [FileEntry] {
        func byName(_ a: FileEntry, _ b: FileEntry) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        return files.sorted { a, b in
            switch self {
            case .added: a.added == b.added ? byName(a, b) : a.added > b.added
            case .name: byName(a, b)
            case .kind: a.kind == b.kind ? byName(a, b) : a.kind < b.kind
            }
        }
    }
}
