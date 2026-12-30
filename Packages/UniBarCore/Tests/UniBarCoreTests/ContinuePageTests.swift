import Foundation
import Testing
@testable import UniBarCore

struct ContinuePageTests {
    @Test func crossingRowsDoesNotCountAsRestingOnAFile() {
        let start = CGPoint(x: 80, y: 120)
        #expect(RowSelection.settled(from: start, to: start))
        #expect(RowSelection.settled(from: start, to: CGPoint(x: 82, y: 118)))
        #expect(RowSelection.settled(from: start, to: CGPoint(x: 80, y: 116)))
        #expect(!RowSelection.settled(from: start, to: CGPoint(x: 83, y: 117)))
        #expect(!RowSelection.settled(from: start, to: CGPoint(x: 80, y: 110)))
        #expect(!RowSelection.settled(from: start, to: CGPoint(x: 110, y: 119)))
    }

    @Test func focusedSearchExpandsOnlyTheRequestedGroups() {
        for group: SearchGroup in [.apps, .files, .windows, .closed, .commands] {
            for scope in LauncherScope.allCases where scope != .all {
                if scope.includes(group) {
                    #expect(scope.limit(for: group) > LauncherScope.all.limit(for: group))
                } else {
                    #expect(scope.limit(for: group) == 0)
                }
            }
        }
        #expect(LauncherScope.all.limit(for: .files) == 6)
        #expect(LauncherScope.all.limit(for: .apps) == 12)
    }

    @Test func invisibleHelpersDoNotPopulateDesktopTwo() {
        let first = WindowPlace(space: 1, display: 1, desktop: 1)
        let second = WindowPlace(space: 4, display: 1, desktop: 2)
        let helpers = [window(10, ""), window(11, "")]
        let memberships = [10: [4, 1], 11: [4, 1], 12: [1, 4], 13: [4]]
        let places = [1: first, 4: second]
        #expect(OtherWindows.byDesktop(helpers, memberships: memberships, places: places, showing: [1]).isEmpty)
        var shared = window(12, "Shared")
        shared.isHere = true
        let mixed = OtherWindows.byDesktop(helpers + [shared, window(13, "Remote"), shared], memberships: memberships, places: places, showing: [1])
        #expect(mixed[4]?.map(\.id) == [12, 13])
        #expect(mixed[1]?.map(\.id) == [12])
        #expect(mixed[4]?.first?.place == second)
    }

    @Test func untitledWindowsRemainIndividuallySelectable() {
        let windows = (0..<32).map { window($0, "") }
        let rows = OtherWindows.rows(windows, recent: [25, 30], shownFiles: [], limit: windows.count, groupUntitled: false)
        #expect(rows.count == 32)
        #expect(rows.prefix(2).map(\.id) == [25, 30])
        #expect(OtherWindows.rows(windows, recent: [], shownFiles: [], limit: 32).first?.count == 32)
    }

    @Test func searchCategoriesCoverEachResultOnce() {
        let groups: [SearchGroup] = [.apps, .windows, .closed, .files, .steps, .switches, .commands]
        #expect(groups.filter(LauncherScope.all.includes) == groups)
        #expect(groups.filter(LauncherScope.windows.includes) == [.windows, .closed])
        #expect(groups.filter(LauncherScope.actions.includes) == [.steps, .switches, .commands])
        for group in groups {
            #expect(LauncherScope.allCases.filter { $0 != .all && $0.includes(group) }.count == 1)
        }
    }

    @Test func tabVisitsAdjacentTilesAndWraps() {
        let items = [(2, CGRect(x: 55, y: 1, width: 45, height: 24)), (3, CGRect(x: 0, y: 30, width: 100, height: 24)),
                     (1, CGRect(x: 0, y: 2, width: 45, height: 24))]
        #expect(KeyRows.tab(1, backward: false, in: items) == 2)
        #expect(KeyRows.tab(2, backward: false, in: items) == 3)
        #expect(KeyRows.tab(3, backward: false, in: items) == 1)
        #expect(KeyRows.tab(1, backward: true, in: items) == 3)
        #expect(KeyRows.tab(0, backward: true, in: []) == nil)
    }

    func window(_ id: Int, _ title: String, app: String = "Safari", desktop: Int = 2, file: String? = nil) -> OtherWindow {
        OtherWindow(id: id, title: title, app: app, place: WindowPlace(space: desktop + 100, display: 1, desktop: desktop), file: file)
    }
    func seen(_ spaces: [Int], onScreen: Bool = false, hidden: Bool = false) -> Bool {
        OtherWindows.isElsewhere(spaces: spaces, showing: [1], isOnScreen: onScreen, isAppHidden: hidden)
    }

    // MARK: Windows on other desktops

    @Test func onlyWindowsTheUserCanFindThereAreListed() {
        #expect(seen([4]))
        #expect(!seen([1], onScreen: true))          // visible now
        #expect(!seen([4, 1]))                       // an app's helper windows, shown nowhere
        #expect(!seen([4], hidden: true))            // the user has hidden the app
        #expect(!seen([]))
    }
    @Test(arguments: [1, 2, 3, 12]) func aWindowThatShowsNowhereIsOnNoDesktop(desktops: Int) {
        let all = Array(1...desktops)
        for now in all {                             // whichever desktop shows
            #expect(OtherWindows.desktops(spaces: all, showing: [now], isHere: false).isEmpty)      // a helper that belongs to every desktop
            #expect(OtherWindows.desktops(spaces: all, showing: [now], isHere: true) == all)        // a window the user put on all desktops
            for home in all {
                #expect(OtherWindows.desktops(spaces: [home], showing: [now], isHere: home == now) == [home])
                #expect(OtherWindows.desktops(spaces: [home], showing: [now], isHere: false) == (home == now ? [] : [home]))
            }
        }
        #expect(OtherWindows.desktops(spaces: [], showing: [1], isHere: false).isEmpty)
    }
    @Test func twoDisplaysShowADesktopEach() {
        #expect(OtherWindows.desktops(spaces: [1, 2, 3], showing: [1, 3], isHere: false).isEmpty)
        #expect(OtherWindows.desktops(spaces: [2], showing: [1, 3], isHere: false) == [2])
    }
    @Test func fullScreenAppsComeAfterDesktopsAndHaveNoNumber() {
        let full = OtherWindow(id: 9, title: "Film", app: "TV", place: WindowPlace(space: 7, display: 1, desktop: nil), file: nil)
        #expect(OtherWindows.rows([full, window(1, "Mail")], recent: [], shownFiles: [], limit: 4).map(\.title) == ["Mail", "Film"])
    }
    @Test func everyEndOfADesktopSwitchHasAnAnswer() {
        #expect(DesktopArrival.arrived.next(windowFound: true) == .focus)
        #expect(DesktopArrival.alreadyThere.next(windowFound: true) == .focus)
        #expect(DesktopArrival.arrived.next(windowFound: false) == .bringAppForward)
        #expect(DesktopArrival.failed("Turn on the shortcut").next(windowFound: false) == .explain("Turn on the shortcut"))
        #expect(DesktopArrival.cancelled.next(windowFound: true) == .nothing)       // the user chose something else meanwhile
    }

    @Test func theLastUsedWindowIsFirst() {
        let rows = OtherWindows.rows([window(1, "Mail"), window(2, "Docs")], recent: [2, 1], shownFiles: [], limit: 4)
        #expect(rows.map(\.title) == ["Docs", "Mail"])
    }
    @Test func aWindowWhoseFileIsAlreadyListedIsNotRepeated() {
        let rows = OtherWindows.rows([window(1, "Budget", file: "/f/budget"), window(2, "Mail")], recent: [], shownFiles: ["/f/budget"], limit: 4)
        #expect(rows.map(\.title) == ["Mail"])
    }
    @Test func windowsWithoutATitleBecomeOneLineForEachAppAndDesktop() {
        let rows = OtherWindows.rows([window(1, ""), window(2, ""), window(3, "", desktop: 3)], recent: [], shownFiles: [], limit: 4)
        #expect(rows.map(\.title) == ["Safari", "Safari"])
        #expect(rows.map(\.count) == [2, 1])
        #expect(rows.map(\.place.desktop) == [2, 3])
    }
    @Test func theListOfWindowsStaysShort() {
        #expect(OtherWindows.rows((1...9).map { window($0, "w\($0)") }, recent: [], shownFiles: [], limit: 4).count == 4)
    }

    // MARK: What the page says

    @Test func thePageAlwaysSaysWhatIsGoingOn() {
        #expect(ContinueState.of(isOn: false, isPermitted: true, files: 3, windows: 2) == .off)
        #expect(ContinueState.of(isOn: true, isPermitted: false, files: 3, windows: 2) == .needsPermission)
        #expect(ContinueState.of(isOn: true, isPermitted: true, files: 0, windows: 0) == .learning)
        #expect(ContinueState.of(isOn: true, isPermitted: true, files: 0, windows: 1) == .ready)
        #expect(ContinueState.of(isOn: true, isPermitted: true, files: 1, windows: 0) == .ready)
    }

    // MARK: Keyboard

    @Test func theArrowsGoThroughAllRowsAndStopAtTheEnds() {
        let rows = ["file-a", "file-b", "window-1"]
        #expect(RowSelection.move("file-b", by: 1, in: rows) == "window-1")
        #expect(RowSelection.move("window-1", by: 1, in: rows) == "window-1")
        #expect(RowSelection.move("file-a", by: -1, in: rows) == "file-a")
        #expect(RowSelection.move(nil, by: 1, in: rows) == "file-a")
        #expect(RowSelection.move("file-a", by: 1, in: []) == nil)
    }
    @Test func aListThatChangesKeepsTheSelectedRow() {
        #expect(RowSelection.kept("b", was: ["a", "b", "c"], now: ["x", "a", "b"]) == "b")
        #expect(RowSelection.kept("b", was: ["a", "b", "c"], now: ["a", "c"]) == "c")
        #expect(RowSelection.kept("c", was: ["a", "b", "c"], now: ["a", "b"]) == "b")
        #expect(RowSelection.kept("a", was: ["a"], now: []) == nil)
    }

    // MARK: Search

    @Test func theBestMatchStaysSelectedUntilTheUserChooses() {
        // Commands arrive while the user types, and a better match moves to the top.
        #expect(RowSelection.shown("slack", hasChosen: false, was: ["slack", "safari"], now: ["safari", "slack"]) == "safari")
        #expect(RowSelection.shown("slack", hasChosen: true, was: ["safari", "slack"], now: ["save", "safari", "slack"]) == "slack")
        #expect(RowSelection.shown("gone", hasChosen: false, was: ["gone"], now: []) == nil)
    }

    @Test func theGroupWithTheBestMatchIsFirst() {
        #expect(SearchGroup.order([.apps: 4, .files: 1, .windows: 2]) == [.files, .windows, .apps])
    }
    @Test func appsWinWhenMatchesAreEquallyGood() {
        #expect(SearchGroup.order([.commands: 1, .files: 1, .windows: 1, .apps: 1]) == [.apps, .windows, .files, .commands])
    }

    // MARK: Settings

    @Test func olderSettingsFilesGetContinueTurnedOn() throws {
        let file = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json"))
        try file.save(UniBarSettings())
        try Data(#"{"size":"large"}"#.utf8).write(to: file.url)
        let loaded = file.load()
        #expect(loaded.size == .large)
        #expect(loaded.showContinue)
        #expect(loaded.continuePinned.isEmpty && loaded.continueHidden.isEmpty)
    }
}
