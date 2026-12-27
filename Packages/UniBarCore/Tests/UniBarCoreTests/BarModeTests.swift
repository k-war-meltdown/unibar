import Testing
@testable import UniBarCore

struct BarModeTests {
    @Test func modesKeepTheirSavedNames() {
        #expect(BarMode(rawValue: "enhanced") == .enhanced)
        #expect(BarMode(rawValue: "something else") == nil)
    }
}
