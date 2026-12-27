import Foundation

/// A menu command that stands in the bar while its app is in front. Its titles are the way to it, from the menu down.
public struct KeptCommand: Codable, Equatable, Hashable, Sendable {
    public var path: [String]
    /// What stays the same when the app renames the line, such as "Hide Sidebar" to "Show Sidebar": macOS's name for it, or its keys.
    public var mark: String?
    public init(path: [String], mark: String? = nil) { self.path = path; self.mark = mark }
    public var title: String { path.last ?? "" }

    /// The line in its menu now. Nil when it is not there, or when more than one could be meant.
    public func place(in lines: [(title: String, mark: String?)]) -> Int? {
        if let i = lines.firstIndex(where: { $0.title == title }) { return i }
        let same = lines.indices.filter { mark != nil && lines[$0].mark == mark }
        return same.count == 1 ? same.first : nil
    }
}

extension UniBarSettings {
    public static let mostKept = 3
    public func isKept(_ path: [String], of app: String) -> Bool { keptCommands[app]?.contains { $0.path == path } ?? false }
    public func canKeep(_ path: [String], of app: String) -> Bool { !path.isEmpty && !isKept(path, of: app) && keptCommands[app]?.count ?? 0 < Self.mostKept }
    public mutating func keep(_ path: [String], mark: String? = nil, of app: String) {
        if canKeep(path, of: app) { keptCommands[app, default: []].append(KeptCommand(path: path, mark: mark)) }
    }
    public mutating func drop(_ path: [String], of app: String) {
        keptCommands[app]?.removeAll { $0.path == path }
        if keptCommands[app]?.isEmpty == true { keptCommands[app] = nil }
    }
}

/// Files dropped on a folder of the bar.
public enum FolderDrop {
    /// A free name, as Finder makes it: "Plan 2.pages".
    public static func name(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 } ?? name.endIndex
        return (2...).lazy.map { "\(name[..<dot]) \($0)\(name[dot...])" }.first { !isTaken($0) } ?? name
    }

    /// Without files that are in the folder already, without the folder itself and what it lies in, and without whole disks.
    public static func movable(_ paths: [String], into folder: String) -> [String] {
        func inside(_ path: String, _ parent: String) -> Bool { path.hasPrefix(parent.hasSuffix("/") ? parent : parent + "/") }
        return paths.filter { path in
            let place = path.split(separator: "/").dropLast()
            return path != folder && !inside(folder, path) && !place.elementsEqual(folder.split(separator: "/")) && !place.isEmpty && !place.elementsEqual(["Volumes"])
        }
    }
}
