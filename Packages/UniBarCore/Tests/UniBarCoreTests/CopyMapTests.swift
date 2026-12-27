import CoreGraphics
import Testing
@testable import UniBarCore

struct CopyMapTests {
    let map = CopyMap(copy: CGRect(x: 1800, y: 760, width: 280, height: 256), real: CGRect(x: 1886, y: 32, width: 280, height: 256))
    @Test func pointsLandOnTheSameSpot() {
        #expect(map.realPoint(CGPoint(x: 1800, y: 760)) == CGPoint(x: 1886, y: 32))
        #expect(map.realPoint(CGPoint(x: 1940, y: 888)) == CGPoint(x: 2026, y: 160))
    }
    @Test func outsideIsNil() { #expect(map.realPoint(CGPoint(x: 1799, y: 800)) == nil) }
}
