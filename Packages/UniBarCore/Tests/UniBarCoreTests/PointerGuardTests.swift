import CoreGraphics
import Testing
@testable import UniBarCore

struct PointerGuardTests {
    let one = PointerGuard(displays: [CGRect(x: 0, y: 0, width: 2560, height: 1080)])

    @Test(arguments: [0.0, 1, 4, 5.9, -3]) func topEdgeIsHeldAtSix(y: Double) {
        #expect(one.adjusted(CGPoint(x: 900, y: y), optionHeld: false, buttonDown: false) == CGPoint(x: 900, y: 6))
    }
    @Test func restOfScreenIsUntouched() {
        for y in [6.0, 30, 540, 1074] {
            let p = CGPoint(x: 900, y: y)
            #expect(one.adjusted(p, optionHeld: false, buttonDown: false) == p)
        }
    }
    @Test func optionKeyOrDragLetsThePointerThrough() {
        let p = CGPoint(x: 900, y: 0)
        #expect(one.adjusted(p, optionHeld: true, buttonDown: false) == p)
        #expect(one.adjusted(p, optionHeld: false, buttonDown: true) == p)
    }
    @Test func hotCornerStaysReachable() {
        let corner = PointerGuard(displays: one.displays, rightCornerOpen: true)
        #expect(corner.adjusted(CGPoint(x: 2559, y: 0), optionHeld: false, buttonDown: false).y == 0)
        #expect(corner.adjusted(CGPoint(x: 0, y: 0), optionHeld: false, buttonDown: false).y == 6)
    }
    // When any menu closes while the pointer is at the bottom edge, the Dock comes out at once and ignores its delay.
    @Test(arguments: [1074.5, 1077, 1079, 1079.99]) func theDockNeverFindsThePointerAtTheBottomEdge(y: Double) {
        for isDown in [true, false] { #expect(one.adjusted(CGPoint(x: 900, y: y), optionHeld: false, buttonDown: isDown) == CGPoint(x: 900, y: 1074)) }
        #expect(one.adjusted(CGPoint(x: 900, y: y), optionHeld: true, buttonDown: false).y == 1074, "Option opens other menus in the bar, and those close too")
        #expect(one.adjusted(CGPoint(x: 900, y: 1073), optionHeld: false, buttonDown: false).y == 1073, "the rest of the bar is free")
    }
    @Test func aHotCornerAtTheBottomStillWorks() {
        let left = CGPoint(x: 0, y: 1079), right = CGPoint(x: 2559, y: 1079)
        let open = PointerGuard(displays: one.displays, bottomLeftOpen: true)
        #expect(open.adjusted(left, optionHeld: false, buttonDown: false) == left)
        #expect(open.adjusted(right, optionHeld: false, buttonDown: false).y == 1074, "only the corner that does something")
        #expect(PointerGuard(displays: one.displays, bottomRightOpen: true).adjusted(right, optionHeld: false, buttonDown: false) == right)
    }
    @Test func aDisplayBelowCanStillBeReached() {
        let two = PointerGuard(displays: [CGRect(x: 0, y: 0, width: 2560, height: 1080), CGRect(x: 0, y: 1080, width: 1440, height: 900)])
        #expect(two.adjusted(CGPoint(x: 700, y: 1079), optionHeld: false, buttonDown: false).y == 1079)
        #expect(two.adjusted(CGPoint(x: 2000, y: 1079), optionHeld: false, buttonDown: false).y == 1074)
        #expect(two.adjusted(CGPoint(x: 700, y: 1979), optionHeld: false, buttonDown: false).y == 1974)
    }
    /// In a full-screen app the bar comes when the pointer rests on a strip at the edge. The held pointer has to reach that strip.
    @Test func theHeldPointerStillCallsTheBarInFullScreen() {
        let held = one.adjusted(CGPoint(x: 900, y: 1079.99), optionHeld: false, buttonDown: false)
        #expect(1080 - held.y < PointerGuard.edgeStrip)
    }
    @Test func displayAboveCanStillBeReached() {
        let two = PointerGuard(displays: [CGRect(x: 0, y: 0, width: 2560, height: 1080), CGRect(x: 0, y: -900, width: 1440, height: 900)])
        #expect(two.adjusted(CGPoint(x: 700, y: 0), optionHeld: false, buttonDown: false).y == 0)
        #expect(two.adjusted(CGPoint(x: 2000, y: 0), optionHeld: false, buttonDown: false).y == 6)
        #expect(two.adjusted(CGPoint(x: 700, y: -900), optionHeld: false, buttonDown: false).y == -894)
    }
    @Test func onlyOptionAtTheTopAsksForTheTopBar() {
        let corner = PointerGuard(displays: one.displays, rightCornerOpen: true)
        #expect(one.asksForTopBar(CGPoint(x: 900, y: 0), optionHeld: true))
        #expect(!one.asksForTopBar(CGPoint(x: 900, y: 0), optionHeld: false))
        #expect(!one.asksForTopBar(CGPoint(x: 900, y: 20), optionHeld: true))
        #expect(!corner.asksForTopBar(CGPoint(x: 2559, y: 0), optionHeld: false))
    }
    @Test func belowAnotherDisplayTheEdgeNeedsNoOption() {
        let two = PointerGuard(displays: [CGRect(x: 0, y: 0, width: 2560, height: 1080), CGRect(x: 0, y: -1080, width: 2560, height: 1080)])
        #expect(two.asksForTopBar(CGPoint(x: 900, y: 2), optionHeld: false))
        #expect(!two.asksForTopBar(CGPoint(x: 900, y: -1078), optionHeld: false))
        #expect(!two.asksForTopBar(CGPoint(x: 900, y: 20), optionHeld: false))
    }
}
