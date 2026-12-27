import CoreGraphics
import Testing
@testable import UniBarCore

struct BarGeometryTests {
    let bar = BarGeometry(display: CGRect(x: 0, y: 0, width: 2560, height: 1080), height: 44, sideMargin: 8, bottomMargin: 6)

    @Test func theGlassFloatsButTheWindowTouchesTheEdge() {
        #expect(bar.panel == CGRect(x: 0, y: 0, width: 2560, height: 50))
        #expect(bar.glass == CGRect(x: 8, y: 6, width: 2544, height: 44))
        #expect(bar.reserved == 56)
    }
    @Test func clicksAtTheScreenEdgeHitTheBar() {
        #expect(bar.clickPoint(CGPoint(x: 700, y: 0)) == CGPoint(x: 700, y: 7))
        #expect(bar.clickPoint(CGPoint(x: 0, y: 0)) == CGPoint(x: 8, y: 7))
        #expect(bar.clickPoint(CGPoint(x: 700, y: 30)) == CGPoint(x: 700, y: 30))
    }
    @Test func aSecondDisplayKeepsItsOwnOrigin() {
        let left = BarGeometry(display: CGRect(x: -1440, y: 180, width: 1440, height: 900), height: 44, sideMargin: 0, bottomMargin: 0)
        #expect(left.panel == CGRect(x: -1440, y: 180, width: 1440, height: 44))
        #expect(left.glass == CGRect(x: 0, y: 0, width: 1440, height: 44))
    }

    @Test func bothEndsReachTheirButtonsEvenInTheFloatingMargins() {
        #expect(bar.itemPoint(.zero) == CGPoint(x: 17, y: 11))
        #expect(bar.itemPoint(CGPoint(x: 2559, y: 0)) == CGPoint(x: 2543, y: 11))
        #expect(bar.itemPoint(CGPoint(x: 123, y: 25)) == CGPoint(x: 123, y: 25))
        #expect(bar.itemPoint(CGPoint(x: -1, y: 1)) == nil)
        #expect(bar.itemPoint(CGPoint(x: 33, y: 51)) == nil)
    }

    @Test func launcherAtTheAbsoluteScreenCorner() {
        let edge = BarGeometry(display: CGRect(x: -1920, y: 0, width: 1920, height: 1080), height: 36, sideMargin: 0, bottomMargin: 0)
        #expect(edge.itemPoint(.zero) == CGPoint(x: 9, y: 5))
        #expect(edge.itemPoint(CGPoint(x: 1919, y: 35)) == CGPoint(x: 1911, y: 31))
    }
}
