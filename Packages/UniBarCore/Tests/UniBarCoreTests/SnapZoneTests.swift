import CoreGraphics
import Testing
@testable import UniBarCore

struct SnapZoneTests {
    let area = CGRect(x: 0, y: 0, width: 2560, height: 1024)      // the display above the bar
    func frame(_ zone: SnapZone) -> CGRect { zone.frame(in: area, gap: 8, current: CGSize(width: 800, height: 600)) }

    @Test func halvesAndFill() {
        #expect(frame(.left) == CGRect(x: 8, y: 8, width: 1268, height: 1008))
        #expect(frame(.right) == CGRect(x: 1284, y: 8, width: 1268, height: 1008))
        #expect(frame(.fill) == CGRect(x: 8, y: 8, width: 2544, height: 1008))
    }
    @Test func quartersAndCenter() {
        #expect(frame(.topLeft) == CGRect(x: 8, y: 8, width: 1268, height: 500))
        #expect(frame(.bottomRight) == CGRect(x: 1284, y: 516, width: 1268, height: 500))
        #expect(frame(.center) == CGRect(x: 880, y: 212, width: 800, height: 600))
    }
    @Test func thirdsFillTheWholeWidth() {
        #expect(abs(frame(.rightThird).maxX - 2552) < 0.01)
        #expect(abs(frame(.middleThird).minX - frame(.leftThird).maxX - 8) < 0.01)
    }
}
