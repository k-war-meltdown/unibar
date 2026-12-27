import AppKit
import SwiftUI
import UniBarCore

struct FoundCommand: Identifiable, Sendable {
    let line: AXMenuLine
    let path: [String]
    let order: Int
    var id: Int { order }
}

/// Reads every command of one app while the user types.
@MainActor @Observable final class CommandIndex {
    private(set) var commands: [FoundCommand] = []
    private(set) var isReading = false
    @ObservationIgnored private var task: Task<Void, Never>?

    /// The app in front.
    func read(_ menus: MenuController) { let titles = menus.titles; read { titles } }

    /// Any open app.
    func read(pid: pid_t) {
        read {
            let client = AXClient.shared
            guard let bar = await client.child(client.app(pid), kAXMenuBarAttribute) else { return [] }
            return await client.lines(ofMenu: bar).filter { !$0.title.isEmpty }
        }
    }

    private func read(_ titles: @escaping @MainActor () async -> [AXMenuLine]) {
        task?.cancel()
        commands = []
        isReading = true
        task = Task {
            defer { if !Task.isCancelled { isReading = false } }
            let end = Date.now.addingTimeInterval(2)
            var level: [(AXNode, [String])] = await titles().compactMap { line in line.submenu.map { ($0, [line.title]) } }
            for _ in 0..<8 where !level.isEmpty {
                var next: [(AXNode, [String])] = []
                for (menu, path) in level {
                    if Task.isCancelled || Date.now > end || commands.count > 4000 { return }
                    let lines = await AXClient.shared.lines(ofMenu: menu)
                    // The query may now name another app. Never append a late answer to its index.
                    guard !Task.isCancelled else { return }
                    for line in lines where !line.isSeparator && line.isEnabled {
                        if let sub = line.submenu { next.append((sub, path + [line.title])) } else {
                            commands.append(FoundCommand(line: line, path: path + [line.title], order: commands.count))
                        }
                    }
                }
                level = next
            }
        }
    }
    func stop() { task?.cancel(); task = nil; isReading = false }

    @concurrent nonisolated static func matches(_ commands: [FoundCommand], _ query: String, limit: Int = 8) async -> [(FoundCommand, Int)] {
        best(commands, for: query, limit: limit)
    }

    /// The best matches with their `SearchRank`. An app can have thousands of commands, so this may run off the main thread.
    nonisolated static func best(_ commands: [FoundCommand], for query: String, limit: Int) -> [(FoundCommand, Int)] {
        guard limit > 0 else { return [] }
        let scored = commands.compactMap { c in SearchRank.score(c.line.title, for: query).map { (c, $0) } }.filter { CommandSafety.allows($0.0.line.title, score: $0.1) }
        return Array(scored.sorted { ($0.1, $0.0.path.count, $0.0.order) < ($1.1, $1.0.path.count, $1.0.order) }.prefix(limit))
    }
}

/// A search field on glass: large text and no box. Everything it finds stands above it.
struct SearchField<End: View>: View {
    let prompt: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let move: (Int) -> Void
    let submit: () -> Void
    @ViewBuilder let end: End

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).frame(width: 24).accessibilityHidden(true)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.system(size: 15)).focused(isFocused)
                .onSubmit(submit)
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
            if !text.isEmpty {
                CloseButton(label: "Clear search") { text = ""; isFocused.wrappedValue = true }
                    .help("Clear search")
            }
            end
        }
        .padding(.horizontal, Metrics.rowSide).frame(height: 40)
        .background { RowShade(rest: 0.055) }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.rowCorner, style: .continuous)
                .strokeBorder(isFocused.wrappedValue ? Color(nsColor: .keyboardFocusIndicatorColor).opacity(0.65) : Color(nsColor: .separatorColor))
                .allowsHitTesting(false)
        }
    }
}

/// A command with its menu and its keys. The symbol stands where other rows have their picture, so all names start at the same place.
struct CommandRow: View {
    let command: FoundCommand
    let isSelected: Bool
    /// Set when the command belongs to an app that is not in front.
    var app: String?
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "filemenu.and.selection").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).frame(width: 24)
            Text(command.line.title).lineLimit(1)
            Text(([app].compactMap(\.self) + command.path.dropLast()).joined(separator: " › ")).foregroundStyle(.secondary).font(.callout).lineLimit(1)
            Spacer()
            Text(MenuShortcut.text(character: command.line.character, modifiers: command.line.modifiers, glyph: command.line.glyph) ?? "")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.tallRow)
        .background { RowShade(isChosen: isSelected) }
        .contentShape(.rect)
    }
}

/// "Keep in Bar" for the right click on a found command.
struct KeepButton: View {
    let path: [String]
    let menus: MenuController
    /// Nil for the app in front.
    var app: String?
    var body: some View {
        let isKept = menus.isKept(path, of: app)
        Button(isKept ? "Remove from Bar" : "Keep in Bar") { menus.toggleKept(path, of: app) }.disabled(!isKept && !menus.hasRoomToKeep(for: app))
    }
}
