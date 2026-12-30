import Foundation
import Testing
@testable import UniBarCore

struct HistoryFileTests {
    @Test func undoKeepsInterveningWorkAndHonorsWindowClear() {
        var history = WorkHistory()
        let start = Date.now.addingTimeInterval(-60)
        history.note("/same", app: "a", from: start, to: .now)
        history.note("/restore", app: "a", from: start, to: .now)
        history.close("secret", app: "a", name: "One", used: 60, last: .now)
        let removed = history.removeForUndo(app: "a")
        history.note("/same", app: "b", from: start, to: .now)
        history.note("/new", app: "b", from: start, to: .now)
        history.restoreMissing(removed, includeWindows: false)
        #expect(history.files.map(\.path) == ["/same", "/new", "/restore"])
        #expect(history.files.first?.app == "b")
        #expect(history.windows.isEmpty)
    }

    @Test func closedWindowUndoRespectsClearPrivacyAndNewerRows() throws {
        let now = Date.now, window = ClosedWindow(title: "Private", app: "app", name: "One", last: now.addingTimeInterval(-15))
        var history = WorkHistory(windows: [window]), settings = UniBarSettings()
        let removal = history.removeForUndo(window, generation: 1)
        let removed = try #require(removal)
        func restore(_ generation: Int) -> Bool {
            history.restore(removed, generation: generation, settings: settings, now: now)
        }
        #expect(!restore(2))
        settings.remembersWindows = false
        #expect(!restore(1))
        settings.remembersWindows = true
        settings.continueSkips = ["app"]
        #expect(!restore(1))
        #expect(history.windows.isEmpty)
        settings.continueSkips = []
        #expect(restore(1))
        #expect(history.windows == [window])
        history.close(window.title, app: window.app, name: window.name, used: 60, last: now)
        #expect(!restore(1))
        let staleRemoval = history.removeForUndo(window, generation: 1)
        #expect(staleRemoval == nil)
        #expect(history.windows.map(\.last) == [now])
    }

    @Test func orderedHistorySurvivesImmediateQuit() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "history.json")
        let disk = HistoryFile(url: url)
        var history = try await disk.load()
        history.note("/test", app: "a", from: .now.addingTimeInterval(-50), to: .now)
        history.close("secret", app: "a", name: "One", used: 60, last: .now)
        disk.save(history)
        disk.forgetWindows()
        await disk.flush()
        let saved = WorkHistory.load(from: url)
        #expect(saved.files.count == 1)
        #expect(saved.windows.isEmpty)
        try Data("invalid".utf8).write(to: url)
        await #expect(throws: DecodingError.self) { try await disk.load() }
        disk.forgetWindows()
        await disk.flush()
        #expect(try Data(contentsOf: url) == Data("invalid".utf8))
    }
}
