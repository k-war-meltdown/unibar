import CoreGraphics
import Testing
@testable import UniBarCore

/// Rules that came out of fixed issues.
struct RefinementTests {
    let display = CGRect(x: 0, y: 0, width: 2560, height: 1080)

    // 1. No window is seen at the top.
    @Test func aFirstOpeningIsCoveredWidely() {
        let icon = CGRect(x: 2100, y: 0, width: 30, height: 30), area = CopyPlace.firstCover(below: icon, display: display)
        #expect(area.contains(CGRect(x: 2000, y: 26, width: 410, height: 677)))
        #expect(area.minY == 24)
        #expect(display.contains(area))
    }
    @Test func aWindowThatIsWhereItBelongsIsLeftAlone() {
        #expect(PanelRule.step(frame: place, place: place, settled: nil, opened: top.origin) == .settle)
    }
    @Test func aNewWindowIsMoved() { #expect(PanelRule.step(frame: top, place: place, settled: nil, opened: top.origin) == .move) }
    @Test func aWindowTheUserDraggedStaysThere() {
        #expect(PanelRule.step(frame: place.offsetBy(dx: -300, dy: -200), place: place, settled: place.size, opened: top.origin) == .leave)
    }
    @Test func aWindowThatJumpsBackToTheTopIsMovedAgain() {
        #expect(PanelRule.step(frame: top.offsetBy(dx: 3, dy: 0), place: place, settled: place.size, opened: top.origin) == .move)
    }
    @Test func aWindowThatChangedItsSizeIsMovedAgain() {
        let taller = CGRect(x: 1800, y: 340, width: 410, height: 720), itsPlace = CGRect(x: 1800, y: 297, width: 410, height: 720)
        #expect(PanelRule.step(frame: taller, place: itsPlace, settled: place.size, opened: top.origin) == .move)
    }
    private var top: CGRect { CGRect(x: 2000, y: 26, width: 410, height: 677) }
    private var place: CGRect { CGRect(x: 1800, y: 340, width: 410, height: 677) }

    // 16. Only windows that hang from the top belong to the icon.
    @Test func onlyWindowsAtTheTopBelongToAnIcon() {
        #expect(PanelRule.hangs(top, display: display))
        #expect(PanelRule.hangs(CGRect(x: 1728, y: -44, width: 410, height: 312), display: display))
        #expect(!PanelRule.hangs(display, display: display))                                               // an overlay over everything
        #expect(!PanelRule.hangs(CGRect(x: 0, y: 0, width: 2560, height: 30), display: display))              // the top bar itself
        #expect(!PanelRule.hangs(CGRect(x: 1012, y: 955, width: 84, height: 77), display: display))
    }

    // 22. Menus have a wide invisible border.
    @Test func theInvisibleBorderOfAMenuIsFound() {
        #expect(CopyPlace.border(of: CGRect(x: 1728, y: -44, width: 410, height: 312), display: display) == 75)
        #expect(CopyPlace.border(of: top, display: display) == 0)
    }

    // 17. Lines that macOS does not draw.
    @Test func linesAtTheEndsAndDoubleLinesAreDropped() {
        #expect(MenuLines.kept([true, false, true, true, false, true]) == [1, 2, 4])
        #expect(MenuLines.kept([false, false]) == [0, 1])
        #expect(MenuLines.kept([true, true]) == [])
    }

    // 2. Switches.
    @Test func theDockAndStageManagerHaveAWayThatAlwaysWorks() {
        #expect(SwitchWay.all(for: "com.apple.dock.autohide", hasState: true) == [.click, .press, .dockShortcut])
        #expect(SwitchWay.all(for: "com.apple.windowmanager.stagemanager", hasState: true) == [.click, .press, .stageManagerSetting])
    }
    @Test func aControlWithoutAStateIsClickedOnlyOnce() {
        #expect(SwitchWay.all(for: "com.apple.controls.screenshot.record-selection", hasState: false) == [.click])
    }

    // 4. The app in front.
    @Test func theAppMacOSNamesWinsOverAnOlderAnswer() {
        #expect(FrontApp.pick(named: "claude", reported: "chatgpt", own: "unibar", last: "chatgpt") == "claude")
    }
    @Test func uniBarItselfNeverCounts() {
        #expect(FrontApp.pick(named: "unibar", reported: "unibar", own: "unibar", last: "claude") == "claude")
        #expect(FrontApp.pick(named: nil, reported: "claude", own: "unibar", last: "chatgpt") == "claude")
    }

    // 6. Previews.
    @Test func emptyBordersAreCutOffAPicture() {
        var alpha = [UInt8](repeating: 0, count: 100 * 50)
        for y in 10..<30 { for x in 5..<45 { alpha[y * 100 + x] = 255 } }
        #expect(PictureTrim.content(alpha: alpha, width: 100, height: 50) == CGRect(x: 5, y: 10, width: 40, height: 20))
        #expect(PictureTrim.content(alpha: [UInt8](repeating: 0, count: 5000), width: 100, height: 50) == nil)
    }

    // 10. Live text.
    @Test func changingDigitsDoNotChangeTheMeasuredText() {
        #expect(StableText.measured("CPU 54° GPU 41°") == StableText.measured("CPU 61° GPU 38°"))
        #expect(StableText.measured("CPU 9°") != StableText.measured("CPU 10°"))
    }

    // 3. Settings.
    @Test func hoverSettingsHaveUsefulDefaults() {
        let s = UniBarSettings()
        #expect(s.hoverEffect == .magnify && s.hoverShows == .previews)
        #expect((0...1).contains(s.hoverStrength) && (0...1).contains(s.hoverSmoothness) && s.hoverDelay > 0)
    }

    // 23. What shows is up to the user.
    @Test func theUserDecidesHowManySmallIconsShow() {
        #expect(WhatShows.trayCounts(total: 12, most: 4) == [4, 0])
        #expect(WhatShows.trayCounts(total: 12, most: 0) == [0])
        #expect(WhatShows.trayCounts(total: 7, most: UniBarSettings.allIcons) == [7, 6, 5, 0])
        #expect(WhatShows.trayCounts(total: 3, most: 9) == [3, 0])
        #expect(WhatShows.trayCounts(total: 0, most: 4) == [0])
    }
    @Test func foldedAppsShowOnlyAfterTheThreeDots() {
        #expect(!WhatShows.isInBar(.fold, unfolded: false) && WhatShows.isInBar(.fold, unfolded: true))
        #expect(WhatShows.isInBar(.show, unfolded: false) && !WhatShows.isInBar(.hide, unfolded: true))
    }

    // 26. macOS's own pills: Now Playing, app control, timers.
    @Test func everyLivePillIsFound() {
        #expect(LivePill.owner("live-activity-pill-com.apple.MediaRemoteUIService") == LivePill.media)
        #expect(LivePill.owner("live-activity-pill-com.apple.accessibility.AXVisualSupportAgent") == LivePill.appControl)
        #expect(LivePill.owner("live-activity-pill-com.example.timer") == "com.example.timer")
        #expect(LivePill.owner("com.apple.menuextra.clock") == nil)
    }
    /// The list of apps that control others is there for the user's safety, so it is never covered, not even for a moment.
    @Test func theAppControlPanelIsNeverCovered() {
        #expect(LivePill.isProtected(LivePill.appControl))
        #expect(!LivePill.isProtected(LivePill.media) && !LivePill.isProtected("com.example.timer"))
    }

    // 20. A shrunk and tilted picture has another shape than its window.
    @Test func aSkewedPreviewIsNotUsed() {
        #expect(PictureTrim.fits(picture: CGSize(width: 440, height: 236), window: CGSize(width: 1204, height: 646)))
        #expect(!PictureTrim.fits(picture: CGSize(width: 440, height: 320), window: CGSize(width: 1722, height: 870)))
    }

    // 27. Each pill can be hidden on its own.
    @Test func everyPillCanBeHiddenOnItsOwn() {
        var s = UniBarSettings()
        #expect(s.shows(pillOf: LivePill.media) && s.shows(pillOf: LivePill.appControl) && s.shows(pillOf: "com.example.timer"))
        s.hide(pillOf: LivePill.media)
        #expect(!s.shows(pillOf: LivePill.media) && s.shows(pillOf: LivePill.appControl))
        s.hide(pillOf: LivePill.appControl)
        #expect(!s.shows(pillOf: LivePill.appControl) && s.shows(pillOf: "com.example.timer"))
    }

    // 28. Only what can be seen of a window counts for its place.
    @Test func theEmptyPartOfAWindowDoesNotCount() {
        let window = CGRect(x: 1529, y: 31, width: 408, height: 960)
        // The panel fills the upper part of the window, as found in a picture scaled to 220 by 220.
        let seen = CopyPlace.visible(frame: window, content: CGRect(x: 33, y: 0, width: 154, height: 44), grid: 220)
        #expect(abs(seen.width - 286) < 6 && abs(seen.height - 192) < 6 && seen.minY == 31)
        #expect(CopyPlace.visible(frame: window, content: CGRect(x: 1, y: 1, width: 218, height: 218), grid: 220) == window)
        #expect(CopyPlace.visible(frame: window, content: nil, grid: 220) == window)
    }

    // 32. A click in a panel reaches the button under it, as macOS listed them for Now Playing.
    @Test func aClickReachesTheRightButton() {
        let back = CGRect(x: 1634, y: 134, width: 48, height: 48), pause = CGRect(x: 1708, y: 133, width: 50, height: 50)
        let time = CGRect(x: 1598, y: 106, width: 270, height: 29), all = [time, back, pause]
        #expect(PanelHit.index(at: CGPoint(x: 1733, y: 158), in: all) == 2)
        #expect(PanelHit.index(at: CGPoint(x: 1658, y: 120), in: all) == 0)
        #expect(PanelHit.index(at: CGPoint(x: 1704, y: 158), in: all) == 2)          // just beside it
        #expect(PanelHit.index(at: CGPoint(x: 1610, y: 70), in: all) == nil)
        #expect(PanelHit.value(at: 1733, in: time, from: 0, to: 200) == 100)
        #expect(PanelHit.value(at: 9999, in: time, from: 0, to: 200) == 200)
    }

    // 33. macOS counts nine pictures in a second as a recording and then pushes pills out of its bar. Five in 1.5 seconds were fine.
    @Test func picturesStayFarBelowARecording() {
        var budget = PictureBudget()
        var taken: [Double] = []
        for step in 0..<400 { let now = Double(step) * 0.05; if budget.take(at: now, urgent: step % 3 == 0) { taken.append(now) } }
        for start in taken { #expect(taken.filter { $0 >= start && $0 < start + 1 }.count <= 3) }
        for start in taken { #expect(taken.filter { $0 >= start && $0 < start + 10 }.count <= 11) }       // two a second for ten seconds were too many
        #expect(taken.count > 15)
    }
    @Test func aClickGetsItsPictureBeforeTheRoutineOnes() {
        var budget = PictureBudget()
        #expect(budget.take(at: 0, urgent: false) && !budget.take(at: 0.3, urgent: false) && budget.take(at: 0.3, urgent: true))
    }

    // 34. Pills keep their places and never double.
    @Test func pillsKeepTheirPlaces() {
        var slots = PillSlots()
        #expect(slots.update(["timer", LivePill.media, LivePill.appControl], isRecording: false) == [LivePill.appControl, LivePill.media, "timer"])
        #expect(slots.update([LivePill.media, LivePill.media], isRecording: true) == [LivePill.appControl, LivePill.media, "timer"])
        #expect(slots.update([LivePill.media], isRecording: false).contains(LivePill.appControl))            // missing once is not gone
        #expect(slots.update([LivePill.media], isRecording: false) == [LivePill.appControl, LivePill.media, "timer"])
        #expect(slots.update([LivePill.media], isRecording: false) == [LivePill.media])
    }
}
