import Testing
@testable import UniBarCore

struct DesktopMoveTests {
    @Test func stepsBetweenDesktops() {
        #expect(DesktopMove.between(1, and: 3) == .right(2))
        #expect(DesktopMove.between(2, and: 1) == .left(1))
        #expect(DesktopMove.between(2, and: 2) == nil)
    }
}
