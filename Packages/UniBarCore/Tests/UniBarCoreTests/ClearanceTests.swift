import CoreGraphics
import Testing
@testable import UniBarCore

/// Accessibility coordinates: the origin is top left and y grows downwards.
struct ClearanceTests {
    let display = CGRect(x: 0, y: 0, width: 2560, height: 1080)
    func fixed(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> CGRect? {
        Clearance.fixed(window: CGRect(x: x, y: y, width: w, height: h), display: display, barTop: 1024)
    }

    @Test func aTallWindowIsShortened() { #expect(fixed(0, 0, 2560, 1080) == CGRect(x: 0, y: 0, width: 2560, height: 1024)) }
    @Test func aWindowThatFitsIsLeftAlone() { #expect(fixed(100, 100, 800, 600) == nil) }
    @Test func fourPointsOfOverlapAreIgnored() { #expect(fixed(100, 800, 800, 227) == nil) }
    @Test func aLowWindowMovesUpInsteadOfCollapsing() { #expect(fixed(100, 900, 800, 170) == CGRect(x: 100, y: 854, width: 800, height: 170)) }
    @Test func aWindowOnAnotherDisplayIsLeftAlone() { #expect(fixed(3000, 0, 800, 1080) == nil) }
}
