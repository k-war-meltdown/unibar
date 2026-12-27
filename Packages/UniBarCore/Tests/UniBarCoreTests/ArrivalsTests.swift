import Foundation
import Testing
@testable import UniBarCore

struct ArrivalsTests {
    let now = Date(timeIntervalSince1970: 1_798_200_000)
    func ago(_ minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }
    func file(_ name: String, _ minutes: Double, folder: String = "Downloads") -> ArrivedFile { ArrivedFile(path: "/Users/me/\(folder)/\(name)", added: ago(minutes)) }
    func names(_ files: [ArrivedFile], _ history: WorkHistory = WorkHistory(), shown: Set<String> = [], limit: Int = 3,
               _ change: (inout ContinueContext) -> Void = { _ in }) -> [String] {
        var context = ContinueContext(now: now, calendar: .current)
        change(&context)
        return Arrivals.rows(files, history, context, shown: shown, limit: limit).map(\.name)
    }

    @Test func theNewestIsFirstAndSaysWhenAndWhere() {
        let files = [file("a.zip", 60), file("shot.png", 2, folder: "Desktop"), file("b.pdf", 30), file("c.pdf", 90)]
        #expect(names(files) == ["shot.png", "b.pdf", "a.zip"])
        let first = Arrivals.rows(files, WorkHistory(), ContinueContext(now: now, calendar: .current), shown: [], limit: 1)[0]
        #expect(first.reason == .arrived(ago(2), folder: "Desktop"))
    }
    @Test func onlyTheLastDayCounts() { #expect(names([file("old", 24 * 60 + 1), file("new", 24 * 60 - 1)]) == ["new"]) }
    @Test func aWrongDateInTheFutureIsNotNew() { #expect(names([file("odd", -5000), file("new", 1)]) == ["new"]) }
    @Test func aDownloadShowsOnlyWhenItIsDone() {
        let parts = ["film.mov.download", "film.mov.crdownload", "film.mov.part", "film.mov.PARTIAL", "film.mov.opdownload", "film.tmp", ".hidden"]
        #expect(names(parts.map { file($0, 1) } + [file("film.mov", 2)]) == ["film.mov"])
    }
    @Test func whatYouHaveWorkedOnSinceLeavesTheGroup() {
        let used = WorkFile(path: "/Users/me/Downloads/a.pdf", app: "edit", uses: [WorkUse(ago(20), ago(10))])
        #expect(names([file("a.pdf", 30), file("b.pdf", 40)], WorkHistory(files: [used])) == ["b.pdf"])
        // The same name was downloaded again after that.
        #expect(names([file("a.pdf", 5), file("b.pdf", 40)], WorkHistory(files: [used])) == ["a.pdf", "b.pdf"])
    }
    @Test func nothingShowsTwiceOrAgainstTheUsersWish() {
        let files = [file("shown", 1), file("pinned", 2), file("hidden", 3), file("visible", 4), file("gone", 5), file("left", 6)]
        let left = names(files, shown: ["/Users/me/Downloads/shown"]) {
            $0.pinned = ["/Users/me/Downloads/pinned"]
            $0.hidden = ["/Users/me/Downloads/hidden"]
            $0.visible = ["/Users/me/Downloads/visible"]
            $0.exists = { !$0.hasSuffix("gone") }
        }
        #expect(left == ["left"])
    }
    @Test func searchFindsThemOnceAndTheBestMatchFirst() {
        let known = WorkHistory(files: [WorkFile(path: "/Users/me/Downloads/plan.pdf", app: "edit", uses: [WorkUse(ago(20), ago(10))])])
        let context = ContinueContext(now: now, calendar: .current)
        let found = Arrivals.matches("plan", [file("plan.pdf", 30), file("my plan.png", 5)], ContinueRank.matches("plan", in: known, context, limit: 6), context, limit: 6)
        #expect(found.map(\.name) == ["plan.pdf", "my plan.png"])
    }
    @Test func searchKnowsPinsAlsoWhenTheyWereNeverOpened() {
        var context = ContinueContext(now: now, calendar: .current)
        context.pinned = ["/Users/me/Downloads/Invoice.pdf", "/Users/me/Downloads/Invoice old.pdf", "/Users/me/Downloads/Invoice gone.pdf"]
        context.exists = { !$0.hasSuffix("gone.pdf") }
        // The first one is new. The second one came long ago and is only known as a pin.
        let found = Arrivals.matches("invoice", [file("Invoice.pdf", 5)], [], context, limit: 6)
        #expect(found.map(\.name) == ["Invoice.pdf", "Invoice old.pdf"])
        #expect(found.allSatisfy { $0.isPinned })
        context.hidden = ["/Users/me/Downloads/Invoice.pdf"]
        #expect(Arrivals.matches("invoice", [file("Invoice.pdf", 5)], [], context, limit: 6).map(\.name) == ["Invoice old.pdf"])
    }

    // MARK: The page

    /// Recent files 1, 2, 3 and so on, the newest first.
    func page(recent: Int = 0, pins: Int = 0, new: Int = 0, windows: [OtherWindow] = []) -> WorkPage {
        let files = (0..<recent).map { n in
            WorkFile(path: "/work\(n)/file\(n + 1)", app: "edit", uses: [WorkUse(ago(Double(n) * 60 + 50), ago(Double(n) * 60 + 40))])
        }
        var context = ContinueContext(now: now, calendar: .current)
        context.pinned = (0..<pins).map { "/pins/pin\($0 + 1)" }
        return WorkPage.make(WorkHistory(files: files), context, new: (0..<new).map { file("new\($0 + 1)", Double($0 + 1)) }, windows: windows,
                             recent: [], room: 10)
    }
    func window(_ id: Int, file: String? = nil) -> OtherWindow {
        OtherWindow(id: id, title: "window\(id)", app: "edit", place: WindowPlace(space: 5, display: 1, desktop: 2), file: file)
    }
    func counts(_ page: WorkPage) -> [Int] { [page.open.count, page.closed.count, page.new.count] }

    @Test func eachGroupHasRoomAndFreePlacesAreUsed() {
        let many = (1...12).map { window($0) }
        #expect(counts(page(recent: 9, new: 9, windows: many)) == [4, 3, 3])
        #expect(counts(page(recent: 12)) == [0, 10, 0])
        #expect(counts(page(recent: 1, new: 9, windows: [window(1)])) == [1, 1, 8])
        #expect(counts(page(new: 9, windows: many)) == [7, 0, 3])
        #expect(counts(page(recent: 2, new: 1, windows: [window(1)])) == [1, 2, 1])
        #expect(counts(page()) == [0, 0, 0])
    }
    @Test(arguments: [0, 4, 8, 12]) func pinsNeverPushOutTheRecentWork(pins: Int) {
        let shown = page(recent: 6, pins: pins, new: 3, windows: (1...3).map { window($0) })
        #expect(shown.pinned.count == pins)
        #expect(shown.open.count == 3 && shown.closed.count >= 3 && shown.new.count == 3)
    }
    @Test func nothingShowsInTwoGroups() {
        let shown = page(recent: 3, new: 9, windows: [window(1, file: "/Users/me/Downloads/new2"), window(2, file: "/work1/file2")])
        #expect(shown.open.map(\.id) == [1, 2])
        #expect(!shown.new.contains { $0.name == "new2" })
        #expect(!shown.closed.contains { $0.id == "file-/work1/file2" })
    }

    @Test func nothingIsReadBeforeTheUserAgrees() {
        var settings = UniBarSettings()
        #expect(!settings.readsArrivals)
        #expect(settings.asksForArrivals)
        settings.arrivalsAllowed = true
        #expect(settings.readsArrivals && !settings.asksForArrivals)
        settings.showArrivals = false
        #expect(!settings.readsArrivals && !settings.asksForArrivals)
        settings.showArrivals = true
        settings.showContinue = false
        #expect(!settings.readsArrivals && !settings.asksForArrivals)
    }
}
