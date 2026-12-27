import CoreGraphics
import Testing
@testable import UniBarCore

/// Windows of tray icons open at the top. The user must only ever see them above UniBar.
struct CoverRuleTests {
    let display = CGRect(x: 0, y: 0, width: 2560, height: 1080)
    let icon = CGRect(x: 2180, y: 0, width: 50, height: 24)
    let last = CGRect(x: 2000, y: 26, width: 410, height: 677)          // where a tray app opened last time

    @Test func aWindowThatOpensLargerThanLastTimeIsStillHidden() {
        let area = CoverRule.area(below: icon, last: last, display: display)
        for wider in [0.0, 100, 200] {
            let now = CGRect(x: last.midX - (last.width + wider) / 2, y: 26, width: last.width + wider, height: 750).intersection(display)
            #expect(area.contains(now), "\(wider) points wider")
        }
    }
    @Test func aWindowFarFromItsIconIsHiddenWhereItOpenedLastTime() {
        let far = CGRect(x: 200, y: 26, width: 300, height: 400), area = CoverRule.area(below: icon, last: far, display: display)
        #expect(area.contains(far) && area.contains(CGRect(x: 2000, y: 30, width: 400, height: 600)))
    }
    @Test func anUnknownIconIsCoveredToo() {
        #expect(CoverRule.area(below: icon, last: nil, display: display) == CopyPlace.firstCover(below: icon, display: display))
    }
    @Test func thePrivacyDotsStayFreeAndTheCoverStaysOnTheDisplay() {
        let second = CGRect(x: 2560, y: -200, width: 1440, height: 900)
        for (icon, display) in [(icon, display), (CGRect(x: 3900, y: -200, width: 40, height: 24), second)] {
            for last in [nil, CGRect(x: display.maxX - 100, y: display.minY, width: 400, height: 2000)] {
                let area = CoverRule.area(below: icon, last: last, display: display)
                #expect(area.minY >= display.minY + 24 && display.contains(area))
            }
        }
    }

    @Test func iconsOutsideOfEveryDisplayAreCoveredToo() {
        let second = CGRect(x: 2560, y: 0, width: 1440, height: 900)
        #expect(CoverRule.display(of: icon, among: [display, second]) == 0)
        #expect(CoverRule.display(of: icon.offsetBy(dx: 1000, dy: -30), among: [display, second]) == 1, "the bar is hidden above the display")
        #expect(CoverRule.display(of: CGRect(x: -4000, y: 0, width: 20, height: 24), among: [display, second]) == 0)
        #expect(CoverRule.display(of: icon, among: []) == nil)
    }

    @Test func aSlowAppStaysHiddenUntilItsWindowIsThere() {
        #expect(CoverRule.stays(sinceClick: 2.4, sinceOpen: nil, opensWindows: true))
        #expect(!CoverRule.stays(sinceClick: 1.5, sinceOpen: nil, opensWindows: false), "an icon that opens nothing must not freeze the picture for long")
        #expect(CoverRule.follows(opensWindows: true) > 2.5)
    }
    @Test func aWindowThatComesLateStillGetsItsFullTime() {
        for late in stride(from: 0.1, through: 2.5, by: 0.1) {
            #expect(CoverRule.stays(sinceClick: late, sinceOpen: 0, opensWindows: true), "\(late) s after the click")
            #expect(CoverRule.stays(sinceClick: late + 1.9, sinceOpen: 1.9, opensWindows: true))
        }
        #expect(!CoverRule.stays(sinceClick: 9, sinceOpen: 2.1, opensWindows: true), "never for ever")
    }
    @Test func aJumpOfASlowAppIsLearnedToo() {
        #expect(CoverRule.isJump(sinceOpen: 0.5) && !CoverRule.isJump(sinceOpen: 5))
    }
    @Test func appsThatJumpBackAreHiddenLonger() { #expect(CoverRule.hold(jumps: true) > CoverRule.hold(jumps: false)) }

    @Test func aWindowThatJumpsBackMovesDownAlsoWhileAButtonIsPressed() {
        let back = CGRect(x: 1950, y: 26, width: 510, height: 500)
        #expect(PanelRule.mayMove(back, display: display, isPressed: true, hasSettled: true))
    }
    @Test func theUserCanStillResizeAWindowInItsPlace() {
        let place = CGRect(x: 1900, y: 351, width: 430, height: 690)
        #expect(!PanelRule.mayMove(place, display: display, isPressed: true, hasSettled: true))
        #expect(PanelRule.mayMove(place, display: display, isPressed: false, hasSettled: true))
        #expect(PanelRule.mayMove(place, display: display, isPressed: true, hasSettled: false))
    }
}
