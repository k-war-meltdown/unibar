import CoreGraphics
import Foundation
import Testing
@testable import UniBarCore

/// Menus, icons, disks and other everyday rules.
struct RefineTests {
    @Test func setupsPreservePersonalAndSystemChoices() {
        var s = UniBarSettings()
        s.mode = .enhanced
        s.pinned = ["example"]
        s.continuePinned = ["example.txt"]
        s.trayHidden = ["example"]
        s.hoverShows = .nothing
        for setup in BarSetup.allCases {
            setup.apply(to: &s)
            #expect(s.mode == .enhanced && !s.arrivalsAllowed && !s.welcomeDone)
            #expect(s.pinned == ["example"] && s.continuePinned == ["example.txt"] && s.trayHidden == ["example"])
            let applied = s
            setup.apply(to: &s)
            #expect(applied == s)
        }
        BarSetup.expanded.apply(to: &s)
        #expect(s.look == .automatic && s.size == .large && s.touchesEdges && ReadyStyle.solid.matches(s))
        #expect(s.hoverEffect == .lift && s.autoHide && s.titles == .window && s.showLoad && !s.singleControls)
        BarSetup.standard.apply(to: &s)
        var expected = settingsWithPins()
        expected.autoHide = true
        expected.autoHideHideDelay = 0.29
        #expect(s == expected)
    }

    @Test func smallerSetupsKeepAutoHideAndItsTiming() {
        for setup in [BarSetup.standard, .compact] {
            var s = UniBarSettings()
            s.autoHide = true
            s.autoHideShowDelay = 0.13
            s.autoHideHideDelay = 0.64
            s.autoHideDuration = 0.31
            setup.apply(to: &s)
            #expect(s.autoHide && s.autoHideShowDelay == 0.13 && s.autoHideHideDelay == 0.64 && s.autoHideDuration == 0.31)
        }
    }

    @Test func everyNewSetupSuggestsKeepHiddenOnlyWhenReady() {
        for setup in BarSetup.allCases {
            var s = UniBarSettings()
            setup.apply(to: &s)
            #expect(s.mode == .native)
            #expect(BarSetup.suggestedMode(welcomeDone: s.welcomeDone, current: s.mode, rescueReady: true) == .enhanced)
            #expect(BarSetup.suggestedMode(welcomeDone: false, current: s.mode, rescueReady: false) == .native)
            #expect(BarSetup.suggestedMode(welcomeDone: true, current: s.mode, rescueReady: true) == .native)
            #expect(BarSetup.suggestedMode(welcomeDone: false, current: .unified, rescueReady: true) == .unified)
        }
    }

    @Test func expandedFollowsSystemAppearanceFromEitherOverride() {
        for look in [BarLook.light, .dark] {
            var s = UniBarSettings()
            BarSetup.expanded.apply(to: &s)
            let automatic = s
            s.look = look
            #expect(!BarSetup.expanded.matches(s))
            BarSetup.expanded.apply(to: &s)
            #expect(s == automatic && s.look == .automatic)
        }
    }

    @Test func setupRecognitionUsesDisplayedSliderPrecision() {
        var s = UniBarSettings()
        BarSetup.expanded.apply(to: &s)
        s.hoverStrength = 0.39
        s.hoverDelay = 0.2997
        s.autoHideHideDelay = 0.291
        #expect(BarSetup.allCases.filter { $0.matches(s) } == [.expanded])
        s.autoHideHideDelay = 0.30
        #expect(!BarSetup.expanded.matches(s))
        s.autoHideHideDelay = 0.29
        s.autoHide = false
        #expect(!BarSetup.expanded.matches(s))
    }

    private func settingsWithPins() -> UniBarSettings {
        var value = UniBarSettings()
        value.mode = .enhanced
        value.pinned = ["example"]
        value.continuePinned = ["example.txt"]
        value.trayHidden = ["example"]
        return value
    }

    // Quick choices.
    @Test func everythingShowsWindowsThenAppsHidesRecentAppsAndFoldsPinnedOnes() {
        var s = UniBarSettings()
        QuickChoice.everything.apply(to: &s)
        #expect(s.windowButtons == .whenShort && s.closedApps == .fold && s.recentApps == .hide)
        #expect(s.trayCount == UniBarSettings.allIcons && s.singleControls && s.showLoad && s.showFolders && s.showTrash)
    }
    @Test func theBarTellsWhichQuickChoiceIsInUse() {
        var s = UniBarSettings()
        for choice in QuickChoice.allCases {
            choice.apply(to: &s)
            #expect(QuickChoice.current(s) == choice)
        }
        s.showTrash.toggle()
        #expect(QuickChoice.current(s) == nil)
    }
    @Test func aQuickChoiceLeavesEverythingElseAlone() {
        var s = UniBarSettings()
        (s.size, s.pinned, s.titles, s.trayOrder) = (.large, ["a"], .window, ["x"])
        let before = s
        QuickChoice.everything.apply(to: &s)
        #expect(s.size == before.size && s.pinned == before.pinned && s.titles == before.titles && s.trayOrder == before.trayOrder)
    }

    @Test func runningAppPopupsPreserveHoverChoices() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let file = SettingsFile(url: directory.appending(path: "settings.json"))
        defer { try? FileManager.default.removeItem(at: directory) }
        try file.save(UniBarSettings())
        for choice in HoverShows.allCases {
            try Data(#"{"hoverShows":"\#(choice.rawValue)"}"#.utf8).write(to: file.url)
            var settings = try file.loadForEditing()
            #expect(settings.runningAppHover == choice)
            settings.runningAppPopups = false
            try file.save(settings)
            var saved = try file.loadForEditing()
            #expect(saved.runningAppHover == .nothing)
            #expect(saved.hoverShows == choice)
            #expect(saved.previews)
            saved.runningAppPopups = true
            #expect(saved.runningAppHover == choice)
        }
    }

    // Older settings files.
    @Test func previewsThatWereOffBecomeTheNameOnce() throws {
        let f = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json"))
        try f.save(UniBarSettings())
        try Data(#"{"previews":false,"hoverShows":"previews"}"#.utf8).write(to: f.url)
        var loaded = f.load()
        #expect(loaded.hoverShows == .name)
        loaded.hoverShows = .previews
        try f.save(loaded)
        #expect(f.load().hoverShows == .previews, "the user's new choice stays")
    }

    // The bar without glass, and text on glass.
    @Test func aBarWithoutGlassIsNeverSeeThrough() {
        #expect(BarStyle.fill(background: 0, material: .plain, isPopover: false) >= 0.55)
        #expect(BarStyle.fill(background: 1, material: .clear, isPopover: false) == 1)
    }
    @Test func popoversAlwaysHaveSomethingBehindTheirText() {
        for material in BarGlass.allCases { #expect(BarStyle.fill(background: 0, material: material, isPopover: true) >= 0.25) }
    }
    @Test func aFloatingBarWithoutAnySpaceCountsAsEdgeToEdge() {
        var s = UniBarSettings()
        #expect(s.touchesEdges)
        s.edgeToEdge = false
        #expect(!s.touchesEdges)
        (s.sideMargin, s.bottomMargin, s.roundness) = (0, 0, 0)
        #expect(s.touchesEdges)
    }
    @Test func iconsBesideNamesHaveOneSizeThatDoesNotDependOnWhatIsOpen() {
        var s = UniBarSettings()
        #expect(s.showsNames)
        s.windowButtons = .on
        #expect(!s.showsNames)
        (s.windowButtons, s.titles) = (.off, .none)
        #expect(!s.showsNames)
    }

    // Arrow keys between menus.
    @Test func arrowsWalkFromMenuToMenu() {
        #expect(MenuStep.next(.right, from: 2, of: 5, opensSubmenu: false, isInSubmenu: false) == 3)
        #expect(MenuStep.next(.right, from: 4, of: 5, opensSubmenu: false, isInSubmenu: false) == 0)
        #expect(MenuStep.next(.left, from: 0, of: 5, opensSubmenu: false, isInSubmenu: false) == 4)
    }
    @Test func arrowsInsideSubmenusStayWithMacOS() {
        #expect(MenuStep.next(.right, from: 2, of: 5, opensSubmenu: true, isInSubmenu: false) == nil)
        #expect(MenuStep.next(.left, from: 2, of: 5, opensSubmenu: false, isInSubmenu: true) == nil)
        #expect(MenuStep.next(.right, from: 2, of: 5, opensSubmenu: false, isInSubmenu: true) == 3, "the end of a submenu leads on")
        #expect(MenuStep.next(.right, from: 0, of: 1, opensSubmenu: false, isInSubmenu: false) == nil)
    }

    // Dragging.
    @Test func neighborsMakeRoomForWhatIsDragged() {
        // It started at 100 and is 40 wide.
        #expect(DragRoom.shift(of: 140, from: 100, pointer: 150, width: 40) == -40)
        #expect(DragRoom.shift(of: 180, from: 100, pointer: 150, width: 40) == 0)
        #expect(DragRoom.shift(of: 60, from: 100, pointer: 50, width: 40) == 40)
        #expect(DragRoom.shift(of: 60, from: 100, pointer: 150, width: 40) == 0)
    }
    @Test func aDraggedItemLandsWhereTheGapIs() {
        let order = ["a", "b", "c", "d"], middles = ["a": 20.0, "b": 60, "c": 100, "d": 140]
        #expect(DragRoom.order(order, moving: "a", pointer: 110, middles: middles) == ["b", "c", "a", "d"])
        #expect(DragRoom.order(order, moving: "d", pointer: 10, middles: middles) == ["d", "a", "b", "c"])
        #expect(DragRoom.order(order, moving: "b", pointer: 70, middles: middles) == order)
        // "x" is behind the arrow and cannot be seen, so it stays with its neighbor.
        #expect(DragRoom.order(["a", "x", "b", "c"], moving: "a", pointer: 70, middles: ["a": 20, "b": 60, "c": 100]) == ["x", "b", "a", "c"])
    }

    // Keys in a popover.
    @Test func arrowKeysGoThroughRowsAndTiles() {
        // Two rows, then three tiles side by side. The origin is top left.
        let items = [("wifi", CGRect(x: 8, y: 0, width: 280, height: 28)), ("sound", CGRect(x: 8, y: 28, width: 280, height: 28)),
                     ("a", CGRect(x: 8, y: 60, width: 90, height: 40)), ("b", CGRect(x: 104, y: 60, width: 90, height: 40)), ("c", CGRect(x: 200, y: 60, width: 90, height: 40))]
        func go(_ from: String?, _ key: ArrowKey) -> String? { KeyRows.next(from, key, in: items) }
        #expect(go(nil, .down) == "wifi" && go(nil, .up) == "c")
        #expect(go("wifi", .down) == "sound" && go("sound", .down) == "a")
        #expect(go("a", .right) == "b" && go("b", .left) == "a" && go("c", .up) == "sound")
        #expect(go("c", .down) == "c" && go("wifi", .up) == "wifi")
        #expect(go("sound", .right) == nil, "a row alone in its line gives the key to a slider or a page")
    }

    // Typing in a folder.
    @Test func typingFindsTheFirstNameThatStartsWithIt() {
        let names = ["Invoice.pdf", "éclair.txt", "Notes.md", "inbox"]
        #expect(TypeSelect.index(of: "in", in: names) == 0)
        #expect(TypeSelect.index(of: "inb", in: names) == 3)
        #expect(TypeSelect.index(of: "E", in: names) == 1)
        #expect(TypeSelect.index(of: "zz", in: names) == nil && TypeSelect.index(of: "", in: names) == nil)
    }
    @Test func aPauseStartsANewName() {
        var typed = TypeSelect()
        #expect(typed.add("i", at: 0) == "i" && typed.add("n", at: 0.4) == "in")
        #expect(typed.add("n", at: 2) == "n")
    }

    // Menu bar icons.
    @Test func theFirstIconsOfTheUsersOrderStandInTheBar() {
        #expect(IconPlaces.shown(["a", "b", "c", "d"], count: 2) == ["a", "b"])
        #expect(IconPlaces.shown(["a"], count: 4) == ["a"] && IconPlaces.shown(["a"], count: 0).isEmpty)
    }
    @Test func anIconTheUserAsksForComesIntoTheBar() {
        #expect(IconPlaces.bringForward("d", in: ["a", "b", "c", "d"]) == ["d", "a", "b", "c"])
    }

    // Apps on another disk.
    @Test func onlyAppsOnADiskThatCameOrWentAreReadAgain() {
        #expect(DiskRule.isOn("/Volumes/Disk/Apps/A.app", disk: "/Volumes/Disk"))
        #expect(!DiskRule.isOn("/Volumes/Disk 2/A.app", disk: "/Volumes/Disk"))
        #expect(!DiskRule.isOn("/Applications/A.app", disk: "/Volumes/Disk"))
        #expect(DiskRule.isExternal("/Volumes/X/A.app") && !DiskRule.isExternal("/Applications/A.app"))
    }
    @Test func aStandInIconIsReadAgainAndNeverKept() {
        #expect(DiskRule.mayKeep(isStandIn: false, isThere: true))
        #expect(!DiskRule.mayKeep(isStandIn: true, isThere: true) && !DiskRule.mayKeep(isStandIn: false, isThere: false))
        #expect(DiskRule.waits.first! <= 1 && DiskRule.waits.reduce(0, +) >= 30, "a disk needs a while after the login")
    }
    @Test func aPinnedAppOfAMissingDiskKeepsItsPlace() {
        #expect(DiskRule.shows(isPinned: true, isThere: false, known: "/Volumes/X/A.app"))
        #expect(!DiskRule.shows(isPinned: true, isThere: false, known: "/Applications/A.app"), "deleted, not unplugged")
        #expect(!DiskRule.shows(isPinned: false, isThere: false, known: "/Volumes/X/A.app"))
        #expect(!DiskRule.shows(isPinned: true, isThere: false, known: nil))
        #expect(DiskRule.shows(isPinned: false, isThere: true, known: nil))
    }
}

/// Every icon in UniBar goes through these rules, whatever app, file or disk it comes from.
struct IconRuleTests {
    @Test(arguments: BarSize.allCases) func theBarUsesOnlySizesMacOSHas(size: BarSize) {
        #expect(IconRule.macOS.contains(IconRule.app(size)) || IconRule.macOS.contains(IconRule.app(size) / 2), "\(IconRule.app(size))")
        #expect(IconRule.macOS.contains(IconRule.small(size)))
        #expect(IconRule.app(size) > IconRule.small(size))
    }
    @Test func everyBarSizeHasItsOwnIconSize() { #expect(Set(BarSize.allCases.map(IconRule.app)).count == 3 && Set(BarSize.allCases.map(IconRule.small)).count == 3) }
    @Test func anExactVersionIsUsedWhereThereIsOne() {
        #expect(IconRule.source(pixels: 24) == .init(points: 24, scale: 1))
        #expect(IconRule.source(pixels: 48) == .init(points: 24, scale: 2), "24 on a Retina display, or 48 on another one")
        #expect(IconRule.source(pixels: 64) == .init(points: 32, scale: 2))
        #expect(IconRule.source(pixels: 32) == .init(points: 32, scale: 1))
    }
    @Test func otherwiseTheNextLargerOneIsMadeSmaller() {
        #expect(IconRule.source(pixels: 20) == .init(points: 24, scale: 1))
        #expect(IconRule.source(pixels: 96) == .init(points: 128, scale: 1))
        #expect(IconRule.source(pixels: 5000) == .init(points: 1024, scale: 2))
    }
    @Test func aSmallVersionThatIsNotTheIconIsNoticed() {
        func plain(_ red: Int, _ green: Int, _ blue: Int) -> [UInt8] { (0..<256).flatMap { _ in [UInt8(red), UInt8(green), UInt8(blue), 255] } }
        let icon = plain(250, 250, 250)
        #expect(!IconRule.isOther(small: icon, large: icon))
        #expect(!IconRule.isOther(small: plain(215, 215, 215), large: icon), "a simpler drawing for small sizes is fine")
        #expect(IconRule.isOther(small: plain(220, 0, 250), large: plain(20, 20, 20)))
        #expect(!IconRule.isOther(small: [], large: icon) && !IconRule.isOther(small: [1, 2, 3], large: icon))
    }
}
