import CoreGraphics
import Foundation
import Testing
@testable import UniBarCore

/// The bar that hides itself: when it comes, when it goes, and how long each takes.
struct AutoHideTests {
    typealias Pointer = AutoHide.Pointer
    let away = Pointer(), edge = Pointer(isAtEdge: true, isOverBar: true), onBar = Pointer(isOverBar: true)

    /// Hidden at second 1, and ready for the pointer.
    func hidden(show: Double = 0, hide: Double = 0.4) -> AutoHide {
        var bar = AutoHide(showDelay: show, hideDelay: hide)
        bar.hide()
        return bar
    }

    // MARK: Coming

    @Test func withoutADelayTheEdgeShowsItAtOnce() {
        var bar = hidden()
        #expect(bar.update(edge, isHeld: false, now: 1) == nil)
        #expect(!bar.isHidden)
    }
    @Test func onlyTheEdgeShowsItNotThePlaceWhereItWillBe() {
        var bar = hidden()
        _ = bar.update(onBar, isHeld: false, now: 1)
        #expect(bar.isHidden)
    }
    @Test func aDelayNeedsThePointerToRest() {
        var bar = hidden(show: 0.3)
        #expect(bar.update(edge, isHeld: false, now: 1) == 1.3)
        #expect(bar.update(edge, isHeld: false, now: 1.2) == 1.3)
        #expect(bar.isHidden)
        _ = bar.update(edge, isHeld: false, now: 1.3)
        #expect(!bar.isHidden)
    }
    @Test func leavingTheEdgeStartsTheDelayAgain() {
        var bar = hidden(show: 0.3)
        _ = bar.update(edge, isHeld: false, now: 1)
        #expect(bar.update(away, isHeld: false, now: 1.1) == nil)
        #expect(bar.update(edge, isHeld: false, now: 1.2) == 1.5)
    }
    @Test func aDragOrADisplayBelowNeedsAMoment() {
        for pointer in [Pointer(isAtEdge: true, isPressed: true), Pointer(isAtEdge: true, isPassage: true)] {
            var bar = hidden()
            #expect(bar.update(pointer, isHeld: false, now: 1) == 1 + AutoHide.careful)
            #expect(bar.isHidden)
            _ = bar.update(pointer, isHeld: false, now: 1 + AutoHide.careful)
            #expect(!bar.isHidden)
        }
    }

    // MARK: Going

    @Test func itGoesAfterTheDelayAndNotBefore() {
        var bar = AutoHide(showDelay: 0, hideDelay: 0.4)
        #expect(bar.update(away, isHeld: false, now: 1) == 1.4)
        #expect(bar.update(away, isHeld: false, now: 1.3) == 1.4)
        #expect(!bar.isHidden)
        #expect(bar.update(away, isHeld: false, now: 1.4) == nil)
        #expect(bar.isHidden)
    }
    @Test func comingBackInTimeKeepsIt() {
        var bar = AutoHide(showDelay: 0, hideDelay: 0.4)
        _ = bar.update(away, isHeld: false, now: 1)
        #expect(bar.update(onBar, isHeld: false, now: 1.3) == nil)
        #expect(bar.update(away, isHeld: false, now: 1.5) == 1.9)
        #expect(!bar.isHidden)
    }
    @Test func anOpenMenuHoldsItAndTheDelayStartsAfterwards() {
        var bar = AutoHide(showDelay: 0, hideDelay: 0.4)
        for now in stride(from: 1.0, to: 9, by: 1) { #expect(bar.update(away, isHeld: true, now: now) == now + AutoHide.heldCheck) }
        #expect(!bar.isHidden)
        #expect(bar.update(away, isHeld: false, now: 9) == 9.4)
        _ = bar.update(away, isHeld: false, now: 9.4)
        #expect(bar.isHidden)
    }
    @Test func earlierWakeAfterHoldReleaseDoesNotHideTooSoonOrRestartTheDelay() {
        var bar = AutoHide(showDelay: 0, hideDelay: 0.5)
        let check = bar.update(away, isHeld: true, now: 1)
        #expect(check == 1 + AutoHide.heldCheck)
        #expect(bar.update(away, isHeld: false, now: 1.05) == 1.55)
        #expect(bar.update(away, isHeld: false, now: 1 + AutoHide.heldCheck) == 1.55)
        #expect(!bar.isHidden)
        #expect(bar.update(away, isHeld: false, now: 1.55) == nil)
        #expect(bar.isHidden)
    }
    @Test func aMenuElsewhereDoesNotBringItBack() {
        var bar = hidden()
        #expect(bar.update(away, isHeld: true, now: 1) == nil)
        #expect(bar.isHidden)
    }

    // MARK: Keyboard

    @Test func aShortcutShowsItLongEnoughForItsMenuToOpen() {
        var bar = hidden(hide: 0)
        bar.show(until: 2)
        #expect(!bar.isHidden)
        #expect(bar.update(away, isHeld: false, now: 1.1) == 2)
        _ = bar.update(away, isHeld: false, now: 2)
        #expect(bar.isHidden)
    }

    // MARK: The edge

    @Test func theEdgeIsThinUnlessThePointerIsHeldAboveIt() {
        let display = CGRect(x: -100, y: 50, width: 1000, height: 800)
        #expect(AutoHide.isAtEdge(CGPoint(x: 10, y: 50), of: display, isGuarded: false))
        #expect(!AutoHide.isAtEdge(CGPoint(x: 10, y: 50 + PointerGuard.depth), of: display, isGuarded: false))
        #expect(AutoHide.isAtEdge(CGPoint(x: 10, y: 50 + PointerGuard.depth), of: display, isGuarded: true))
        #expect(!AutoHide.isAtEdge(CGPoint(x: 10, y: 50 + PointerGuard.edgeStrip + 1), of: display, isGuarded: true))
        #expect(!AutoHide.isAtEdge(CGPoint(x: 901, y: 50), of: display, isGuarded: true))
        #expect(!AutoHide.isAtEdge(CGPoint(x: 10, y: 49), of: display, isGuarded: true))
    }
    @Test(arguments: BarSize.allCases, [0.0, 6.0]) func thePlaceOfTheBarCallsItInEverySize(size: BarSize, margin: Double) {
        let display = CGRect(x: 0, y: 100, width: 2560, height: 1080)
        let bar = BarGeometry(display: display, height: BarStyle.height(size), sideMargin: margin, bottomMargin: margin).panel
        func calls(_ y: Double) -> Bool { AutoHide.isAtEdge(CGPoint(x: 700, y: y), of: display, isGuarded: true, barHeight: bar.height) }
        #expect(calls(100))
        #expect(calls(bar.maxY - 1))
        #expect(!calls(bar.maxY + 1))
    }
    @Test func onlyADisplayRightBelowMakesTheEdgeAPassage() {
        let top = CGRect(x: 0, y: 900, width: 1600, height: 900), below = CGRect(x: 0, y: 0, width: 800, height: 900)
        #expect(AutoHide.isPassage(CGPoint(x: 400, y: 900), of: top, displays: [top, below]))
        #expect(!AutoHide.isPassage(CGPoint(x: 1200, y: 900), of: top, displays: [top, below]))
        #expect(!AutoHide.isPassage(CGPoint(x: 400, y: 0), of: below, displays: [top, below]))
    }

    // MARK: The slide

    @Test func aSlideThatTurnsAroundTakesLessTime() {
        #expect(AutoHide.duration(0.2, distance: 1) == 0.2)
        #expect(AutoHide.duration(0.2, distance: 0.5) < 0.2)
        #expect(AutoHide.duration(0.2, distance: 0.01) >= 0.05)
        #expect(AutoHide.duration(0, distance: 1) == 0)
    }

    // MARK: Settings

    @Test func itIsOffUntilTheUserWantsItAndQuickThen() {
        let s = UniBarSettings()
        #expect(!s.autoHide)
        #expect(s.autoHideShowDelay == 0)
        #expect(s.autoHideHideDelay == 0.4)
        #expect(s.autoHideDuration == 0.2)
    }
    @Test func anOlderFileLoadsAndTheChoicesSurviveSaving() throws {
        let f = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json"))
        try f.save(UniBarSettings())
        try Data(#"{"version":3,"size":"large"}"#.utf8).write(to: f.url)
        #expect(f.load().autoHide == false)
        var s = UniBarSettings()
        (s.autoHide, s.autoHideShowDelay, s.autoHideHideDelay, s.autoHideDuration) = (true, 0.25, 1.5, 0.35)
        try f.save(s)
        #expect(f.load() == s)
    }
    @Test func nonsenseInTheFileCannotLockTheBarAway() {
        let bar = AutoHide(showDelay: 9999, hideDelay: -3)
        #expect(bar.showDelay == AutoHide.longest)
        #expect(bar.hideDelay == 0)
        #expect(AutoHide(showDelay: .nan, hideDelay: .infinity).showDelay == 0)
        #expect(AutoHide.duration(500, distance: 1) == 1)
    }
    @Test func windowsMayUseTheWholeScreenWhileItHides() {
        var s = UniBarSettings()
        #expect(s.keepsWindowsClear)
        s.autoHide = true
        #expect(!s.keepsWindowsClear)
        (s.autoHide, s.keepClear) = (false, false)
        #expect(!s.keepsWindowsClear)
    }
}
