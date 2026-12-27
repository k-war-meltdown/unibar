import Foundation
import Testing
@testable import UniBarCore

// UniBar follows windows, not files.

struct WindowNameTests {
    @Test func severalWindowsOfOneAppShowTheirOwnTitles() {
        #expect(WindowName.button(.app, app: "Safari", title: "Train times — Safari", windows: 3) == "Train times")
        #expect(WindowName.button(.app, app: "Safari", title: "Train times", windows: 1) == "Safari")
        #expect(WindowName.button(.app, app: "Claude", title: "Claude", windows: 2) == "Claude")
        #expect(WindowName.button(.app, app: "Notes", title: "", windows: 2) == "Notes")
    }
    @Test func theOtherChoicesStayAsTheyWere() {
        #expect(WindowName.button(.window, app: "Safari", title: "Train times — Safari", windows: 1) == "Train times — Safari")
        #expect(WindowName.button(.window, app: "Safari", title: "", windows: 1) == "Safari")
    }
    @Test func numbersSpinnersAndTheNameOfTheAppAreNotPartOfATitle() {
        #expect(WindowName.clean("(3) Inbox - Mail", app: "Mail") == "Inbox")
        #expect(WindowName.clean("⠐ Fix the bar", app: "Terminal") == "Fix the bar")
        #expect(WindowName.clean("✳ Fix the bar", app: "Terminal") == "Fix the bar")
        #expect(WindowName.clean("● main.swift", app: "Code") == "main.swift")
        #expect(WindowName.clean("Mail – Inbox", app: "Mail") == "Inbox")
        #expect(WindowName.clean("Mail", app: "Mail").isEmpty)
        #expect(WindowName.clean("🎉 Party", app: "Pages") == "🎉 Party")
        #expect(WindowName.clean("(2026) Plan", app: "Pages") == "(2026) Plan")      // a year is no unread number
    }
    @Test func privateWindowsAreNeverRemembered() {
        #expect(WindowName.remembered("Doctor — Private Browsing", app: "Safari") == nil)
        #expect(WindowName.remembered("News - Google Chrome (Incognito)", app: "Google Chrome") == nil)
        #expect(WindowName.remembered("Claude", app: "Claude") == nil)               // says nothing more than the app
        #expect(WindowName.remembered("Train times — Safari", app: "Safari") == "Train times")
    }
}

struct NewsTests {
    let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func progressThatRanToItsEndIsFinished() {
        var desk = NewsDesk()
        desk.read(progress: ["a": 0.97], now: [:], front: nil, at: now)
        #expect(desk.items.map(\.sign) == [.finished])
    }
    @Test func progressThatStoppedEarlyIsNotCalledFinished() {
        var desk = NewsDesk()
        desk.read(progress: ["a": 0.4], now: [:], front: nil, at: now)
        #expect(desk.items.map(\.sign) == [.ended])
    }
    @Test func progressThatStillRunsOrBelongsToTheAppInFrontIsNoNews() {
        var desk = NewsDesk()
        desk.read(progress: ["a": 0.4, "b": 0.99], now: ["a": 0.6], front: "b", at: now)
        #expect(desk.items.isEmpty)
    }
    @Test func aNewRunTakesTheOldMarkAway() {
        var desk = NewsDesk()
        desk.read(progress: ["a": 1], now: [:], front: nil, at: now)
        desk.read(progress: [:], now: ["a": 0.1], front: nil, at: now)
        #expect(desk.items.isEmpty)
    }
    @Test func onlyABadgeThatGrowsIsNews() {
        var desk = NewsDesk()
        desk.read(badges: ["a": "2", "b": "5"], now: ["a": "3", "b": "4", "c": "1"], front: nil, at: now)
        #expect(Set(desk.items.map(\.app)) == ["a", "c"])
        desk.read(badges: ["a": "3", "c": "1"], now: ["c": "1"], front: nil, at: now)
        #expect(desk.items.map(\.app) == ["c"])                                       // read elsewhere, for example on the phone
    }
    @Test func theMostUrgentComesFirstAndThenTheOldest() {
        var desk = NewsDesk()
        desk.add(.unread, app: "mail", at: now)
        desk.add(.finished, app: "late", at: now.addingTimeInterval(9))
        desk.add(.finished, app: "early", at: now)
        desk.add(.asks, app: "chat", at: now.addingTimeInterval(20))
        #expect(desk.list.map(\.app) == ["chat", "early", "late", "mail"])
    }
    @Test func eachAppHasOneLineWithItsMostUrgentSign() {
        var desk = NewsDesk()
        desk.add(.unread, app: "chat", at: now)
        desk.add(.asks, app: "chat", at: now)
        #expect(desk.list.map(\.sign) == [.asks])
    }
    @Test func aVisitClearsTheAppButNotItsOtherWatchedWindow() {
        var desk = NewsDesk()
        desk.add(.finished, app: "a", at: now)
        desk.add(.changed, app: "a", window: 7, at: now)
        desk.seen("a", window: 3)
        #expect(desk.items.map(\.window) == [7])
        desk.seen("a", window: 7)
        #expect(desk.items.isEmpty)
    }
    @Test func appsThatHaveQuitHaveNoNews() {
        var desk = NewsDesk()
        desk.add(.finished, app: "a", at: now)
        desk.keep(["b"])
        #expect(desk.items.isEmpty)
    }

    @Test func moreOfTheSameSinceTheBreakCountsAsNew() {
        var desk = NewsDesk()
        desk.read(badges: [:], now: ["mail": "1"], front: nil, at: now)
        desk.add(.asks, app: "chat", at: now)
        let left = now.addingTimeInterval(3600)
        #expect(desk.list(since: left).isEmpty)
        desk.read(badges: ["mail": "1"], now: ["mail": "6"], front: nil, at: left.addingTimeInterval(60))
        #expect(desk.list(since: left).map(\.app) == ["mail"])
        #expect(desk.list.first?.app == "chat")
    }

    // MARK: Tell Me When It Changes

    @Test func aTitleThatRestsAfterAChangeIsDue() {
        var watch = TitleWatch()
        #expect(!watch.isDue(at: 100))
        watch.changed(at: 100)
        #expect(!watch.isDue(at: 101))
        #expect(watch.isDue(at: 103))
    }
    @Test func aSpinnerIsDueOnlyWhenItStops() {
        var watch = TitleWatch()
        for second in 0..<30 { watch.changed(at: Double(second)); #expect(!watch.isDue(at: Double(second) + 0.9)) }
        #expect(watch.isDue(at: 32.5))
    }

    // MARK: Since You Left

    @Test func aBreakOfTwentyMinutesIsNoticedAlsoAcrossTheLockScreen() {
        var away = AwayWatch()
        away.tick(idle: 0, window: 5, at: now)
        away.tick(idle: 0, window: 9, at: now.addingTimeInterval(21 * 60))             // nothing was asked while the screen was locked
        #expect(away.last?.window == 5)
        #expect(away.last?.from == now)
    }
    @Test func aShortBreakAndASleepingPointerAreNone() {
        var away = AwayWatch()
        away.tick(idle: 0, window: 5, at: now)
        away.tick(idle: 25 * 60, window: 5, at: now.addingTimeInterval(25 * 60))       // still away
        #expect(away.last == nil)
        away.tick(idle: 1, window: 5, at: now.addingTimeInterval(26 * 60))
        #expect(away.last != nil)
        var short = AwayWatch()
        short.tick(idle: 0, window: 5, at: now)
        short.tick(idle: 0, window: 5, at: now.addingTimeInterval(19 * 60))
        #expect(short.last == nil)
    }
    @Test func theGroupGoesAfterTheFirstLookAndNeverStaysForLong() {
        var away = AwayWatch()
        away.tick(idle: 0, window: 5, at: now)
        away.tick(idle: 0, window: 5, at: now.addingTimeInterval(3600))
        #expect(away.isFresh(at: now.addingTimeInterval(3700)))
        #expect(!away.isFresh(at: now.addingTimeInterval(4 * 3600)))
        away.seen()
        #expect(away.last == nil)
    }
}

struct WorkPageTests {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    var context: ContinueContext { ContinueContext(now: now, calendar: Calendar(identifier: .gregorian)) }
    func window(_ id: Int, _ title: String, app: String = "Safari", desktop: Int = 1, here: Bool = true, file: String? = nil) -> OtherWindow {
        var window = OtherWindow(id: id, title: title, app: app, place: WindowPlace(space: desktop, display: 1, desktop: desktop), file: file)
        window.isHere = here
        return window
    }
    func file(_ path: String, _ hours: Double) -> WorkFile {
        let end = now.addingTimeInterval(-hours * 3600)
        return WorkFile(path: path, app: "x", uses: [WorkUse(end.addingTimeInterval(-600), end)])
    }
    func closed(_ title: String, _ hours: Double, app: String = "com.stickies") -> ClosedWindow {
        ClosedWindow(title: title, app: app, name: "Stickies", last: now.addingTimeInterval(-hours * 3600))
    }
    func page(_ windows: [OtherWindow], _ history: WorkHistory = WorkHistory(), front: Int? = nil, recent: [Int] = [], new: [ArrivedFile] = [],
              context: ContinueContext? = nil) -> WorkPage {
        var context = context ?? self.context
        context.frontWindow = front
        return WorkPage.make(history, context, new: new, windows: windows, recent: recent, room: 10)
    }

    @Test func openWindowsShowWithoutAnyFileAndTheOneInFrontIsLeftOut() {
        let page = page([window(1, "Bar redesign", app: "Claude"), window(2, "Train times"), window(3, "List", app: "Notes", desktop: 3, here: false)],
                        front: 1, recent: [1, 3, 2])
        #expect(page.open.map(\.title) == ["List", "Train times"])
    }
    @Test func anAppWithoutUsefulTitlesGetsOneLine() {
        let page = page([window(1, "ChatGPT", app: "ChatGPT"), window(2, "", app: "ChatGPT"), window(3, "Docs")])
        #expect(page.open.map(\.title) == ["ChatGPT", "Docs"])
        #expect(page.open.first?.count == 2)
    }
    @Test func closedWindowsAndFilesFollowEachOtherByTime() {
        let history = WorkHistory(files: [file("/f/a", 1), file("/f/b", 5)], windows: [closed("Ideas", 3)])
        #expect(page([], history).closed.map(\.id) == ["file-/f/a", "closed-com.stickies/Ideas", "file-/f/b"])
    }
    @Test func whatIsOpenIsNotListedAsClosed() {
        let history = WorkHistory(files: [file("/f/a", 1)], windows: [closed("Ideas", 3)])
        var context = context
        context.visible = ["/f/a"]
        var open = window(4, "Ideas", app: "Stickies")
        open.appID = "com.stickies"
        #expect(page([open, window(5, "a", file: "/f/a")], history, context: context).closed.isEmpty)
    }
    @Test func pinnedFilesHaveAPlaceOfTheirOwnSoReturnGoesBackToTheLastWindow() {
        var context = context
        context.pinned = ["/f/p"]
        let page = page([window(1, "Docs"), window(2, "p", file: "/f/p")], WorkHistory(files: [file("/f/p", 1)]), context: context)
        #expect(page.pinned.map(\.path) == ["/f/p"])
        #expect(page.open.map(\.title) == ["Docs"])
    }
    @Test func everyGroupHasRoomAndNothingPushesTheOthersOut() {
        let history = WorkHistory(files: (1...20).map { file("/f\($0)/\($0)", Double($0)) })
        let new = (1...9).map { ArrivedFile(path: "/d/\($0)", added: now.addingTimeInterval(-Double($0) * 60)) }
        let page = page((1...20).map { window($0, "w\($0)") }, history, new: new)
        #expect(page.open.count == 4 && page.closed.count == 3 && page.new.count == 3)
        #expect(self.page((1...20).map { window($0, "w\($0)") }).open.count == 10)
    }

    // MARK: Remembering

    @Test func onlyWindowsInFrontForAMomentAreRememberedAndThreeDaysAreEnough() {
        var history = WorkHistory()
        history.close("Ideas", app: "s", name: "Stickies", used: 5, last: now)
        #expect(history.windows.isEmpty)
        history.close("Ideas", app: "s", name: "Stickies", used: 60, last: now)
        history.close("Ideas", app: "s", name: "Stickies", used: 60, last: now.addingTimeInterval(50))
        #expect(history.windows.count == 1)
        history.prune(now: now.addingTimeInterval(4 * 86400), keeping: [])
        #expect(history.windows.isEmpty)
    }
    @Test func theLimitsHoldWithoutWaitingForTheDailyCleaning() {
        var history = WorkHistory(windows: [closed("Old", 80)])
        for n in 1...70 { history.close("w\(n)", app: "s", name: "S", used: 60, last: now.addingTimeInterval(Double(n))) }
        #expect(history.windows.count == 60)
        #expect(!history.windows.contains { $0.title == "Old" })
        #expect(page([], WorkHistory(windows: [closed("Old", 80)])).closed.isEmpty)
    }
    @Test func anAppCanBeForgotten() {
        var history = WorkHistory(files: [file("/f/a", 1)], windows: [closed("Ideas", 1), closed("Else", 1, app: "other")])
        history.forget(app: "com.stickies")
        history.forget(app: "x")
        #expect(history.windows.map(\.app) == ["other"])
        #expect(history.files.isEmpty)
    }
    @Test func aHistoryFromBeforeStillOpens() throws {
        let old = Data(#"{"files":[{"path":"/a","app":"x","uses":[]}]}"#.utf8)
        #expect(try JSONDecoder().decode(WorkHistory.self, from: old).files.count == 1)
    }
}

struct SwitchGridTests {
    @Test func aQuickTapNeverLeavesThisDesktop() {
        #expect(SwitchGrid(here: 3, others: 2, columns: 7).start(isFirstActive: true) == 1)
        #expect(SwitchGrid(here: 1, others: 2, columns: 7).start(isFirstActive: true) == 0)
        #expect(SwitchGrid(here: 2, others: 2, columns: 7).start(isFirstActive: false) == 0)
        #expect(!SwitchGrid(here: 0, others: 2, columns: 7).mayTap(0))
        #expect(SwitchGrid(here: 2, others: 2, columns: 7).mayTap(1))
    }
    @Test func bothGroupsStandSideBySideOnlyWhenTheyFit() {
        #expect(SwitchGrid(here: 3, others: 2, columns: 7).rows == [[0, 1, 2, 3, 4]])
        #expect(SwitchGrid(here: 3, others: 2, columns: 4).rows == [[0, 1, 2], [3, 4]])
        #expect(SwitchGrid(here: 5, others: 1, columns: 4).rows == [[0, 1, 2, 3], [4], [5]])
    }
    @Test func theArrowsKeepTheColumn() {
        let grid = SwitchGrid(here: 5, others: 3, columns: 4)
        #expect(grid.move(1, by: 1) == 4)
        #expect(grid.move(4, by: 1) == 5)
        #expect(grid.move(7, by: -1) == 4)
        #expect(grid.move(1, by: -1) == 1)
    }
}

struct QuickLineTests {
    let apps = [LineApp(id: "claude", name: "Claude", isOpen: true), LineApp(id: "safari", name: "Safari", isOpen: true),
                LineApp(id: "chrome", name: "Google Chrome", isOpen: true), LineApp(id: "notes", name: "Notes", isOpen: true),
                LineApp(id: "pages", name: "Pages", isOpen: false), LineApp(id: "left", name: "Left 4 Dead", isOpen: false)]
    func steps(_ text: String) -> [String] {
        QuickLine.steps(text, apps: apps).map { step in
            switch step { case .open(let app): "open \(app.id)"; case .place(let app, let zone): "\(app.id) \(zone.rawValue)" }
        }
    }

    @Test func oneLineArrangesWindows() {
        #expect(steps("claude left safari right") == ["claude left", "safari right"])
        #expect(steps("Claude left, Safari right") == ["claude left", "safari right"])
        #expect(steps("put chrome to the left third and notes top right") == ["chrome leftThird", "notes topRight"])
        #expect(steps("left claude right safari") == ["claude left", "safari right"])
        #expect(steps("safari fill") == ["safari fill"])
    }
    @Test func aClosedAppIsOpenedFirst() {
        #expect(steps("notes left pages right") == ["open pages", "notes left", "pages right"])
    }
    @Test func anythingElseIsAnOrdinarySearch() {
        for text in ["", "claude", "left", "claude left safari", "invitation", "claude left invitation right", "claude left claude right", "left right"] {
            #expect(steps(text).isEmpty, "\(text)")
        }
    }
    @Test func theNameOfAnAppMayContainAPlace() { #expect(steps("left 4 dead left") == ["open left", "left left"]) }

    @Test func switchesAreFoundByNameAndKnowOnAndOff() {
        #expect(QuickLine.toggles("dark mode") == [ToggleMatch(toggle: .darkMode, wants: nil)])
        #expect(QuickLine.toggles("wifi off") == [ToggleMatch(toggle: .wifi, wants: false)])
        #expect(QuickLine.toggles("light mode") == [ToggleMatch(toggle: .darkMode, wants: false)])
        #expect(QuickLine.toggles("unmute") == [ToggleMatch(toggle: .mute, wants: false)])
        #expect(QuickLine.toggles("da").isEmpty)
        #expect(QuickLine.toggles("invitation").isEmpty)
    }
    @Test func aCommandCanNameItsApp() {
        #expect(QuickLine.command("safari new window", apps: apps) == AppCommand(app: apps[1], words: "new window"))
        #expect(QuickLine.command("google chrome new tab", apps: apps)?.app.id == "chrome")
        #expect(QuickLine.command("pages new", apps: apps) == nil)                    // it is not open, so it has no menus
        #expect(QuickLine.command("safari", apps: apps) == nil)
    }
    @Test func aCommandThatCannotBeTakenBackNeedsAClearMatch() {
        #expect(CommandSafety.allows("Delete Note", score: 1))
        #expect(!CommandSafety.allows("Delete Note", score: 4))
        #expect(!CommandSafety.allows("Quit Safari", score: 3))
        #expect(CommandSafety.allows("Export as PDF…", score: 4))
        #expect(CommandSafety.allows("Request Desktop Website", score: 4))
    }
}

struct KeptCommandTests {
    @Test func threeCommandsForEachAppAndNoneTwice() {
        var s = UniBarSettings()
        for name in ["A", "B", "A", "C", "D"] { s.keep(["File", name], of: "app") }
        #expect(s.keptCommands["app"]?.map(\.title) == ["A", "B", "C"])
        #expect(!s.canKeep(["File", "D"], of: "app"))
        #expect(s.canKeep(["File", "D"], of: "other"))
        s.drop(["File", "B"], of: "app")
        #expect(s.keptCommands["app"]?.map(\.title) == ["A", "C"])
        for name in ["A", "C"] { s.drop(["File", name], of: "app") }
        #expect(s.keptCommands.isEmpty)
    }
    @Test func theyFoldAwayBeforeAnythingElse() {
        #expect(CompactStep.steps(trayLevels: 3, windowLevels: 5, menuLevels: 4, keepsCommands: true).first == CompactStep(.menus, to: 1))
        #expect(CompactStep.steps(trayLevels: 3, windowLevels: 5, menuLevels: 4).first == CompactStep(.windows, to: 1))
        #expect(CompactStep.steps(trayLevels: 3, windowLevels: 5, menuLevels: 4, keepsCommands: true, custom: [.clock, .menus]).first == CompactStep(.menus, to: 1))
    }
    @Test func aCommandIsFoundAgainWhenItsNameChanges() {
        let command = KeptCommand(path: ["View", "Hide Sidebar"], mark: "id:toggleSidebar:")
        #expect(command.place(in: [("Show Sidebar", "id:toggleSidebar:"), ("Zoom", "id:zoom:")]) == 0)
        #expect(command.place(in: [("Zoom", "id:zoom:"), ("Hide Sidebar", nil)]) == 1)
        #expect(command.place(in: [("One", "id:toggleSidebar:"), ("Two", "id:toggleSidebar:")]) == nil)     // not sure, so nothing is pressed
        #expect(KeptCommand(path: ["View", "Hide Sidebar"]).place(in: [("Show Sidebar", nil)]) == nil)
    }
    @Test func commandsKeptBeforeHaveNoMark() throws {
        #expect(try JSONDecoder().decode(KeptCommand.self, from: Data(#"{"path":["File","New"]}"#.utf8)).mark == nil)
    }
}

struct FolderDropTests {
    @Test func aFileNeverReplacesAnother() {
        let taken: Set<String> = ["a.txt", "a 2.txt", "Folder"]
        #expect(FolderDrop.name("a.txt") { taken.contains($0) } == "a 3.txt")
        #expect(FolderDrop.name("Folder") { taken.contains($0) } == "Folder 2")
        #expect(FolderDrop.name("b.txt") { taken.contains($0) } == "b.txt")
        #expect(FolderDrop.name(".env") { _ in false } == ".env")
    }
    @Test func aFolderCannotGoIntoItselfAndFilesThatAreThereStay() {
        #expect(FolderDrop.movable(["/d/x", "/d/in/y", "/d/in", "/d", "/other/z", "/Volumes/Disk", "/Volumes/Disk/a"], into: "/d/in") == ["/d/x", "/other/z", "/Volumes/Disk/a"])
    }
}

struct DesktopFacesTests {
    func window(_ id: Int, _ space: Int, _ app: String) -> DesktopFaces.Window { .init(id: id, space: space, app: app) }

    @Test func eachDesktopShowsItsAppsOnceAndAtMostThree() {
        let faces = DesktopFaces.apps([window(1, 10, "notes"), window(2, 10, "notes"), window(3, 10, "mail"),
                                       window(4, 11, "a"), window(5, 11, "b"), window(6, 11, "c"), window(7, 11, "d")])
        #expect(faces[10] == ["notes", "mail"])
        #expect(faces[11] == ["a", "b", "c"])
        #expect(faces[12] == nil)                                                    // an empty desktop stays a dot
    }
    @Test func theIconsKeepTheirPlacesWhateverIsUsedLast() {
        #expect(DesktopFaces.apps([window(9, 1, "late"), window(2, 1, "early")])[1] == ["early", "late"])
    }
    @Test func iconsBecomeDotsBeforeTheAppsLoseTheirNames() {
        let steps = CompactStep.steps(trayLevels: 3, windowLevels: 5, menuLevels: 4)
        #expect(steps.firstIndex(of: CompactStep(.workspaces, to: 1)) ?? 99 < steps.firstIndex(of: CompactStep(.windows, to: 2)) ?? 0)
        #expect(steps.contains(CompactStep(.workspaces, to: 2)))
    }
}
