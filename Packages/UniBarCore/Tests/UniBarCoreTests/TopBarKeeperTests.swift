import Testing
@testable import UniBarCore

struct TopBarKeeperTests {
    /// The bar is away and the app in front has been there for a while.
    func resting() -> TopBarKeeper {
        var keeper = TopBarKeeper()
        keeper.appChanged(now: 0, isNew: false)
        keeper.step(now: 10, .init())
        return keeper
    }
    /// An app that never took on "hide the menu bar" is in front, so macOS holds the bar out.
    func held() -> TopBarKeeper {
        var keeper = TopBarKeeper()
        keeper.appChanged(now: 0, isNew: false)
        keeper.step(now: 0.5, .init(isOut: true))
        keeper.step(now: 10, .init(isOut: true))
        return keeper
    }

    @Test func aNewAppNeverShowsTheBarNotEvenWhileItSlidesIn() {
        var keeper = resting()
        #expect(!keeper.isHiding)
        keeper.appChanged(now: 20, isNew: true)
        #expect(keeper.isHiding)                                            // before the bar moves
        for now in [20.1, 21, 25, 60, 600] {
            keeper.step(now: now, .init(isOut: true))
            #expect(keeper.isHiding)
        }
    }
    @Test func aSlowAppThatDecidesLateIsCovered() {
        var keeper = resting()
        keeper.appChanged(now: 20, isNew: true)
        keeper.step(now: 32, .init())
        #expect(keeper.isHiding)
        keeper.step(now: 33, .init(isOut: true))
        #expect(keeper.isHiding)
        keeper.step(now: 90, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func anOrdinaryAppGetsItsBarBackAfterAMoment() {
        var keeper = resting()
        keeper.appChanged(now: 20, isNew: false)
        keeper.step(now: 21, .init())
        #expect(keeper.isHiding)
        keeper.step(now: 23.5, .init())
        #expect(!keeper.isHiding)
        #expect(!keeper.needsQuickLooks)
    }
    @Test func goingBackToAnOrdinaryAppEndsIt() {
        var keeper = held()
        keeper.appChanged(now: 20, isNew: false)
        keeper.step(now: 20.1, .init(isOut: true)) // still sliding away
        #expect(keeper.isHiding)
        keeper.step(now: 24, .init())
        #expect(!keeper.isHiding)
    }
    @Test func optionAtTheTopEdgeShowsItUntilThePointerLeaves() {
        var keeper = held()
        keeper.edgeTouched()
        #expect(!keeper.isHiding)
        keeper.step(now: 11, .init(isOut: true, pointerIsInBar: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 40, .init(isOut: true, pointerIsInBar: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 41, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func anOpenMenuKeepsTheBar() {
        var keeper = held()
        keeper.edgeTouched()
        keeper.step(now: 11, .init(isOut: true, panelHangs: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 30, .init(isOut: true, panelHangs: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 31, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func thePointerNearTheTopAloneIsNoWish() {
        var keeper = held()
        keeper.step(now: 11, .init(isOut: true, pointerIsInBar: true))
        #expect(keeper.isHiding)
    }
    @Test func theBarTheUserAskedForInAnOrdinaryAppStays() {
        var keeper = resting()
        keeper.edgeTouched()
        for now in stride(from: 11.0, to: 60, by: 1) {
            keeper.step(now: now, .init(isOut: true, pointerIsInBar: true))
            #expect(!keeper.isHiding)
        }
        keeper.step(now: 60.2, .init(isOut: true)) // macOS slides it away by itself
        #expect(!keeper.isHiding)
        keeper.step(now: 61, .init())
        #expect(!keeper.isHiding)
    }
    @Test func anAppThatHoldsTheBarOutLaterIsNoticed() {
        var keeper = resting()
        keeper.step(now: 11, .init(isOut: true)) // may be the keyboard, which goes away again
        #expect(!keeper.isHiding)
        #expect(keeper.needsQuickLooks)
        keeper.step(now: 13, .init(isOut: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 16.5, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func aBarInUseWhenItStartsIsNotTakenAway() {
        var keeper = TopBarKeeper()
        keeper.start(now: 0, .init(isOut: true, pointerIsInBar: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 1, .init(isOut: true, pointerIsInBar: true))
        #expect(!keeper.isHiding)
        keeper.step(now: 2, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func anotherDesktopDoesNotCutTheTimeOfANewAppShort() {
        var keeper = resting()
        keeper.appChanged(now: 20, isNew: true)
        keeper.desktopChanged(now: 21)
        keeper.step(now: 35, .init(isOut: true))
        #expect(keeper.isHiding)
        keeper.step(now: 90, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func anAppThatTakesTheBarAwayForAMomentIsStillKnown() {
        var keeper = held()
        keeper.step(now: 11, .init())
        #expect(keeper.isHiding)
        keeper.step(now: 60, .init(isOut: true))
        #expect(keeper.isHiding)
    }
    @Test func theBarOfTheLastAppSlidingAwayDoesNotMarkAnOrdinaryApp() {
        var keeper = resting()
        keeper.appChanged(now: 20, isNew: false)
        keeper.step(now: 20.1, .init(isOut: true))
        keeper.step(now: 21, .init())
        keeper.step(now: 24, .init())
        #expect(!keeper.isHiding)
    }
    @Test func aMenuNearTheTopDoesNotCallAHiddenBar() {
        var keeper = held()
        keeper.step(now: 11, .init(isOut: true, panelHangs: true))
        #expect(keeper.isHiding)
    }
    @Test func aMenuOpenedWithTheKeyboardKeepsAVisibleBar() {
        var keeper = resting()
        keeper.step(now: 11, .init(isOut: true))
        for now in stride(from: 12.0, to: 40, by: 1) {
            keeper.step(now: now, .init(isOut: true, panelHangs: true))
            #expect(!keeper.isHiding)
        }
    }
}
