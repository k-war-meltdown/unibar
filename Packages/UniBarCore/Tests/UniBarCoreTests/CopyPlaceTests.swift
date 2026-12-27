import CoreGraphics
import Testing
@testable import UniBarCore

struct CopyPlaceTests {
    let display = CGRect(x: 0, y: 0, width: 2560, height: 1080)
    let real = CGRect(x: 1886, y: 32, width: 280, height: 256), copy = CGRect(x: 1800, y: 768, width: 280, height: 256)

    @Test func theCoverHoldsTheShadowButNotThePrivacyDots() {
        #expect(CopyPlace.cover(for: real, display: display) == CGRect(x: 1846, y: 24, width: 360, height: 314))
    }
    @Test func theCoverStaysOnTheDisplay() {
        let edge = CGRect(x: 2400, y: 32, width: 160, height: 100)
        #expect(CopyPlace.cover(for: edge, display: display).maxX == 2560)
    }
    @Test func aSecondWindowKeepsItsPlaceNextToTheFirst() {
        let menu = CGRect(x: 1900, y: 100, width: 120, height: 80)
        #expect(CopyPlace.child(real: menu, parentReal: real, parentCopy: copy, display: display) == CGRect(x: 1814, y: 836, width: 120, height: 80))
    }
    @Test func aSecondWindowNeverLeavesTheDisplay() {
        let long = CGRect(x: 1900, y: 100, width: 120, height: 400)
        #expect(CopyPlace.child(real: long, parentReal: real, parentCopy: copy, display: display).maxY == 1072)
    }
}
