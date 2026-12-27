import Foundation
import Testing
@testable import UniBarCore

struct ContinueRankTests {
    static let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = .gmt; return c }()
    /// Friday, 25 December 2026, 10:00.
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 10))!
    func ago(days: Double = 0, hours: Double = 0, minutes: Double = 0) -> Date { now.addingTimeInterval(-(days * 24 + hours + minutes / 60) * 3600) }
    /// Every use lasts ten minutes and ends at the given time.
    func file(_ name: String, app: String = "edit", folder: String = "/f", minutes: Double = 10, _ uses: Date...) -> WorkFile {
        file(name, app: app, folder: folder, minutes: minutes, all: uses)
    }
    func file(_ name: String, app: String = "edit", folder: String = "/f", minutes: Double = 10, all uses: [Date]) -> WorkFile {
        WorkFile(path: "\(folder)/\(name)", app: app, uses: uses.sorted().map { WorkUse($0.addingTimeInterval(-minutes * 60), $0) })
    }
    func rows(_ files: [WorkFile], _ context: ContinueContext, limit: Int = 5) -> [ContinueRow] {
        ContinueRank.rows(WorkHistory(files: files), context, limit: limit)
    }
    func context(_ change: (inout ContinueContext) -> Void = { _ in }) -> ContinueContext {
        var context = ContinueContext(now: now, calendar: Self.calendar)
        change(&context)
        return context
    }
    func names(_ files: [WorkFile], _ context: ContinueContext, limit: Int = 5) -> [String] {
        ContinueRank.rows(WorkHistory(files: files), context, limit: limit).map(\.name)
    }

    // MARK: What comes first

    @Test func theFileYouJustLeftIsFirst() {
        let daily = file("daily", ago(days: 1), ago(days: 2), ago(days: 3), ago(days: 4), ago(days: 5, hours: 3))
        #expect(names([daily, file("just", ago(minutes: 5))], context()).first == "just")
        // Also when other files were left a little earlier, belong to the app in front, or are a habit.
        let earlier = file("earlier", ago(minutes: 29), ago(days: 1), ago(days: 2), ago(days: 3))
        #expect(names([earlier, file("just", app: "draw", ago(minutes: 1))], context { $0.frontApp = "edit" }).first == "just")
        let habit = rows([file("standup", ago(minutes: 2), ago(days: 1), ago(days: 2), ago(days: 3))], context())
        #expect(habit[0].reason == .recent(ago(minutes: 2)))
    }
    @Test func aFileYouKeepComingBackToBeatsANewerOneTimeFile() {
        let often = file("often", ago(days: 2, hours: 4), ago(days: 3, hours: 5), ago(days: 4, hours: 6))
        #expect(names([file("once", ago(days: 1, hours: 5)), often], context()) == ["often", "once"])
    }
    @Test func manyUsesOnOneDayDoNotCountLikeManyDays() {
        let busy = file("busy", ago(days: 3, hours: 1), ago(days: 3, hours: 2), ago(days: 3, hours: 3), ago(days: 3, hours: 4), ago(days: 3, hours: 5))
        let steady = file("steady", ago(days: 3, hours: 4), ago(days: 4, hours: 5), ago(days: 5, hours: 6))
        #expect(names([busy, steady], context()).first == "steady")
    }
    @Test func filesOfTheAppInFrontMoveUp() {
        let files = [file("photo", app: "draw", ago(days: 1, hours: 4)), file("text", app: "edit", ago(days: 1, hours: 5))]
        #expect(names(files, context()).first == "photo")
        #expect(names(files, context { $0.frontApp = "edit" }).first == "text")
    }

    // MARK: Files that belong together

    @Test func filesYouUseTogetherMoveUpAndSayWhy() {
        let budget = file("budget", ago(days: 1, hours: 3), ago(days: 3, hours: 3), ago(minutes: 1))
        let invoice = file("invoice", ago(days: 1, hours: 3, minutes: 10), ago(days: 3, hours: 3, minutes: 10))
        let other = file("other", ago(hours: 20), ago(days: 2, hours: 6))
        let rows = ContinueRank.rows(WorkHistory(files: [budget, invoice, other]), context { $0.frontFile = "/f/budget" }, limit: 5)
        #expect(rows.map(\.name) == ["invoice", "other"])
        #expect(rows[0].reason == .goesWith("budget"))
    }
    @Test func onceTogetherIsChance() {
        let files = [file("budget", ago(days: 1)), file("invoice", ago(days: 1, minutes: 10))]
        let rows = ContinueRank.rows(WorkHistory(files: files), context { $0.frontFile = "/f/budget" }, limit: 5)
        #expect(rows.map(\.reason) == [.recent(ago(days: 1, minutes: 10))])
    }

    @Test func aShortLookDuringLongWorkBelongsToIt() {
        // Recorded the way the app does it: code from 9 to 12, and five minutes of the spec in between.
        var history = WorkHistory()
        for day in [4.0, 3, 2, 1] {
            let nine = ago(days: day, hours: 1)
            func at(_ minutes: Double) -> Date { nine.addingTimeInterval(minutes * 60) }
            history.note("/f/code", app: "edit", from: at(0), to: at(60))
            history.note("/f/spec", app: "read", from: at(60), to: at(65))
            history.note("/f/code", app: "edit", from: at(65), to: at(180))
        }
        let working = ContinueRank.rows(history, context { $0.frontFile = "/f/code"; $0.now = ago(minutes: 30) }, limit: 5)
        #expect(working.map(\.reason) == [.goesWith("code")])
        let arriving = ContinueRank.rows(history, context { $0.now = ago(minutes: 55) }, limit: 5)
        #expect(arriving.first?.name == "code")
        #expect(arriving.first?.reason == .usual(.daily))       // the start of the work counts, not its end
        let noon = ContinueRank.rows(history, context { $0.now = ago(hours: -2) }, limit: 5)
        #expect(noon.first { $0.name == "code" }?.reason == .recent(ago(days: 1, hours: -2)))
    }

    // MARK: Habits

    @Test func aHabitThatEndedIsNoLongerShown() {
        let stale = file("stale", ago(days: 26), ago(days: 27), ago(days: 28)), current = file("current", ago(days: 1, hours: 4), ago(days: 2, hours: 4))
        let shown = rows([stale, current], context())
        #expect(shown.map(\.name) == ["current", "stale"])
        #expect(shown[1].reason == .recent(ago(days: 26)))
    }
    @Test func aWorkdayHabitIsNotShownOnSunday() {
        let sunday = context { $0.now = now.addingTimeInterval(2 * 86400) }
        let standup = file("standup", all: [0, 1, 2, 3, 4, 7, 8, 9].map { ago(days: $0) })          // Monday to Friday
        #expect(rows([standup], sunday)[0].reason == .recent(ago(days: 0)))
        let monday = context { $0.now = now.addingTimeInterval(3 * 86400) }
        #expect(rows([standup], monday)[0].reason == .usual(.daily))
        let report = file("report", all: [0, 7, 14, 1].map { ago(days: $0) })                        // Fridays and one Thursday
        #expect(rows([report], sunday)[0].reason == .recent(ago(days: 0)))
    }
    @Test func aWeeklyFileIsSeenAmongBusyOnes() {
        let busy = (1...5).map { n in file("busy\(n)", folder: "/p\(n)", all: [1, 2, 3, 4].map { ago(days: $0, hours: 3) }) }
        let shown = rows(busy + [file("report", ago(days: 7), ago(days: 14), ago(days: 21))], context())
        #expect(shown.first?.name == "report")
        #expect(shown.first?.reason == .usual(.weekly))
    }
    @Test func twiceADayIsStillAHabit() {
        let inbox = file("inbox", all: (1...14).flatMap { [ago(days: Double($0)), ago(days: Double($0), hours: -5)] })
        #expect(rows([inbox], context())[0].reason == .usual(.daily))
    }
    @Test func aHabitSurvivesTheChangeToSummerTime() {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        for day in [7, 8, 9] {
            func at(_ day: Int) -> Date { newYork.date(from: DateComponents(year: 2026, month: 3, day: day, hour: 10, minute: 30))! }
            var context = ContinueContext(now: at(day).addingTimeInterval(-1800), calendar: newYork)
            context.frontApp = nil
            #expect(rows([file("log", all: (1...4).map { at(day - $0) })], context)[0].reason == .usual(.daily), "March \(day)")
        }
    }

    @Test func aDailyHabitShowsAroundItsTime() {
        let habit = file("standup", ago(days: 1), ago(days: 2, minutes: 30), ago(days: 3, minutes: -30), ago(days: 4))
        let newer = file("newer", ago(hours: 15), ago(days: 1, hours: 15), ago(days: 2, hours: 15), ago(days: 3, hours: 15))
        let rows = ContinueRank.rows(WorkHistory(files: [newer, habit]), context(), limit: 5)
        #expect(rows.first?.name == "standup")
        #expect(rows.first?.reason == .usual(.daily))
    }
    @Test func atAnotherTimeTheHabitIsNoReason() {
        let habit = file("standup", ago(days: 1, hours: 5), ago(days: 2, hours: 5), ago(days: 3, hours: 5))
        #expect(ContinueRank.rows(WorkHistory(files: [habit]), context(), limit: 5)[0].reason == .recent(ago(days: 1, hours: 5)))
    }
    @Test func aWeeklyHabitShowsOnItsDayOnly() {
        let report = file("report", ago(days: 7), ago(days: 14), ago(days: 21))
        #expect(ContinueRank.rows(WorkHistory(files: [report]), context(), limit: 5)[0].reason == .usual(.weekly))
        let monday = context { $0.now = now.addingTimeInterval(3 * 86400) }
        #expect(ContinueRank.rows(WorkHistory(files: [report]), monday, limit: 5)[0].reason != .usual(.weekly))
        #expect(ContinueRank.rows(WorkHistory(files: [report]), monday, limit: 5)[0].reason != .usual(.daily))
    }
    @Test func aHabitAroundMidnightWorks() {
        let midnight = Self.calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 0, minute: 10))!
        let late = [1.0, 2, 3].map { midnight.addingTimeInterval(-$0 * 86400 - 1800) }
        let rows = ContinueRank.rows(WorkHistory(files: [file("log", all: late)]), context { $0.now = midnight }, limit: 5)
        #expect(rows[0].reason == .usual(.daily))
    }
    @Test func aFileUsedAllDayIsNoHabit() {
        let uses = (1...3).flatMap { day in (0..<6).map { ago(days: Double(day), hours: Double($0) * 1.5) } }
        let rows = ContinueRank.rows(WorkHistory(files: [file("all", all: uses)]), context(), limit: 5)
        #expect(rows[0].reason == .recent(ago(days: 1)))
    }

    // MARK: No noise

    @Test func whatYouAlreadySeeIsLeftOut() {
        let files = [file("front", ago(minutes: 1)), file("beside", ago(minutes: 3)), file("gone", ago(hours: 3))]
        #expect(names(files, context { $0.frontFile = "/f/front"; $0.visible = ["/f/beside"] }) == ["gone"])
    }
    @Test func lookingThroughAFolderDoesNotFloodTheList() {
        let photos = (0..<8).map { file("photo\($0)", folder: "/photos", minutes: 0.5, ago(minutes: 40 + Double($0))) }
        let work = [file("plan", ago(days: 2)), file("notes", ago(days: 3))]
        #expect(names(photos + work, context()) == ["photo0", "photo1", "plan", "notes", "photo2"])       // free places are used
        #expect(names(photos + work, context(), limit: 4) == ["photo0", "photo1", "plan", "notes"])
    }
    @Test func theFirstDayShowsAllRealWork() {
        let documents = (1...5).map { file("doc\($0)", folder: "/Users/me/Documents", ago(hours: Double($0))) }
        #expect(names(documents, context()) == ["doc1", "doc2", "doc3", "doc4", "doc5"])
    }
    @Test func hiddenFilesNeverShow() {
        let files = [file("a", ago(hours: 1)), file("b", ago(hours: 2))]
        #expect(names(files, context { $0.hidden = ["/f/a"] }) == ["b"])
    }
    @Test func deletedFilesAndUnpluggedDrivesDoNotShow() {
        let files = [file("a", ago(hours: 1)), file("b", ago(hours: 2))]
        #expect(names(files, context { $0.exists = { $0 != "/f/a" } }) == ["b"])
    }

    // MARK: Open on another desktop, pins and limits

    @Test func aFileOpenOnAnotherDesktopSaysWhere() {
        let third = WindowPlace(space: 9, display: 1, desktop: 3)
        let rows = ContinueRank.rows(WorkHistory(files: [file("a", ago(hours: 1))]), context { $0.elsewhere = ["/f/a": third] }, limit: 5)
        #expect(rows[0].reason == .open(third))
    }
    @Test func pinsComeFirstInTheirOwnOrder() {
        let files = [file("a", ago(minutes: 5)), file("b", ago(days: 30)), file("c", ago(days: 20))]
        let rows = ContinueRank.rows(WorkHistory(files: files), context { $0.pinned = ["/f/b", "/f/c"]; $0.visible = ["/f/b"] }, limit: 5)
        #expect(rows.map(\.name) == ["b", "c", "a"])
        #expect(rows.map(\.isPinned) == [true, true, false])
    }
    @Test func aMissingPinStaysAndSaysSo() {
        let rows = ContinueRank.rows(WorkHistory(), context { $0.pinned = ["/f/b"]; $0.exists = { _ in false } }, limit: 5)
        #expect(rows.map(\.name) == ["b"])
        #expect(rows[0].isMissing)
    }
    @Test func pinsNeverPushOutEverythingLearned() {
        let pins = (0..<6).map { "/f/p\($0)" }, files = (0..<6).map { file("n\($0)", ago(days: Double($0) + 0.2), ago(days: Double($0) + 1.3)) }
        let shown = names(files, context { $0.pinned = pins })
        #expect(shown.count == 9)
        #expect(shown.suffix(3) == ["n0", "n1", "n2"])
    }
    @Test func theSameHistoryAlwaysGivesTheSameOrder() {
        let files = (0..<20).map { file("n\($0)", folder: "/f\($0)", ago(days: 1)) }
        #expect(names(files, context(), limit: 20) == names(files.reversed(), context(), limit: 20))
    }

    @Test func aFullHistoryIsRankedQuickly() {
        let files = (0..<300).map { n in file("n\(n)", folder: "/f\(n)", all: (0..<60).map { ago(days: Double($0) / 2, hours: Double(n % 24)) }) }
        let start = ContinuousClock.now
        _ = rows(files, context { $0.frontFile = "/f0/n0" })
        #expect(ContinuousClock.now - start < .milliseconds(500))        // a slow test build; the app itself is several times faster
    }

    // MARK: Searching

    @Test func typingFindsAnyRememberedFileAlsoOnesInView() {
        let files = [file("Budget 2025.xlsx", ago(days: 40)), file("Budget 2026.xlsx", ago(hours: 1)), file("Notes.md", ago(minutes: 5))]
        let found = ContinueRank.matches("budget", in: WorkHistory(files: files), context { $0.visible = ["/f/Budget 2026.xlsx"] }, limit: 5)
        #expect(found.map(\.name) == ["Budget 2026.xlsx", "Budget 2025.xlsx"])
    }
    @Test func searchLeavesOutHiddenAndMissingFiles() {
        let files = [file("plan a", ago(hours: 1)), file("plan b", ago(hours: 1)), file("plan c", ago(hours: 1))]
        let found = ContinueRank.matches("plan", in: WorkHistory(files: files), context { $0.hidden = ["/f/plan a"]; $0.exists = { $0 != "/f/plan b" } }, limit: 5)
        #expect(found.map(\.name) == ["plan c"])
    }
}
