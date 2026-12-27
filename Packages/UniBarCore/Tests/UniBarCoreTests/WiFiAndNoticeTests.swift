import CoreGraphics
import Testing
@testable import UniBarCore

struct WiFiRuleTests {
    /// macOS answers "Missing password" (-3900) when an app joins a known network, because the saved password stays with macOS.
    @Test func aNetworkWithAPasswordOpensSettingsAlsoWhenTheMacKnowsIt() {
        #expect(WiFiRule.press(isOpen: false, isKnown: true, isCurrent: false) == .settings)
        #expect(WiFiRule.press(isOpen: false, isKnown: false, isCurrent: false) == .settings)
    }
    @Test func anOpenNetworkIsJoinedAtOnce() { #expect(WiFiRule.press(isOpen: true, isKnown: false, isCurrent: false) == .join) }
    @Test func theNetworkInUseIsNotJoinedAgain() { #expect(WiFiRule.press(isOpen: true, isKnown: true, isCurrent: true) == .settings) }
    @Test func theNetworkInUseIsAlwaysFirstAlsoWhenTheSearchMissedIt() {
        #expect(WiFiRule.order(["a", "b", "c"], current: "b") == ["b", "a", "c"])
        #expect(WiFiRule.order(["a", "c"], current: "b") == ["b", "a", "c"])
        #expect(WiFiRule.order(["a"], current: nil) == ["a"])
    }
    /// macOS makes one real search in 10 seconds. Before that it gives the last result again, which is empty after Wi-Fi was off.
    @Test func anEmptyResultIsAskedAgainUntilMacOSReallySearches() {
        var waited = 0.0, tries = 1
        while let pause = WiFiRule.pause(found: 0, tries: tries, isOn: true) { waited += pause; tries += 1 }
        #expect(waited > 10 && waited < 20 && tries < 10)
        #expect(WiFiRule.pause(found: nil, tries: 1, isOn: true) != nil, "a search that failed counts, too")
    }
    @Test func aResultOrASwitchedOffWiFiEndsTheSearch() {
        #expect(WiFiRule.pause(found: 3, tries: 1, isOn: true) == nil)
        #expect(WiFiRule.pause(found: nil, tries: 1, isOn: false) == nil)
    }
}

struct NoticeRuleTests {
    let window = CGRect(x: 0, y: 0, width: 2560, height: 1080)
    let banner = CGRect(x: 2200, y: 42, width: 344, height: 74)
    func place(_ window: CGRect, _ notices: [CGRect], other: Bool = false) -> CGPoint? {
        NoticeRule.place(window: window, notices: notices, hasOther: other, home: .zero, ceiling: 8, floor: 1036)
    }
    @Test func aBannerGoesAboveTheBar() { #expect(place(window, [banner]) == CGPoint(x: 0, y: 920)) }
    @Test func itStaysThereOnceItIsInItsPlace() { #expect(place(window.offsetBy(dx: 0, dy: 920), [banner.offsetBy(dx: 0, dy: 920)]) == nil) }
    @Test func aBannerThatGrowsKeepsItsLowerEdge() {
        let grown = CGRect(x: 2200, y: 962, width: 344, height: 160)
        #expect(place(window.offsetBy(dx: 0, dy: 920), [grown]) == CGPoint(x: 0, y: 834))
    }
    @Test func severalBannersAllStayAboveTheBar() {
        #expect(place(window, [banner, banner.offsetBy(dx: 0, dy: 90)]) == CGPoint(x: 0, y: 830))
    }
    @Test func moreThanFitsStartsAtTheTop() { #expect(place(window, [CGRect(x: 2200, y: 42, width: 344, height: 1100)]) == CGPoint(x: 0, y: -34)) }
    @Test func notificationCenterItselfStaysAndComesBack() {
        #expect(place(window, [banner], other: true) == nil)
        #expect(place(window.offsetBy(dx: 0, dy: 920), [banner], other: true) == .zero)
    }
    /// While Notification Center closes, its widgets go first and its notifications stay for half a second.
    @Test func notificationCenterIsStillItselfWhileItCloses() {
        #expect(NoticeRule.isCenter(sinceWidgets: 0) && NoticeRule.isCenter(sinceWidgets: 0.6))
        #expect(!NoticeRule.isCenter(sinceWidgets: 1.5), "a notification that stays goes above the bar again")
        #expect(!NoticeRule.isCenter(sinceWidgets: nil))
    }
    /// While it opens, its old notifications can come before its widgets.
    @Test func whatCouldBeNotificationCenterWaitsForAMoment() {
        #expect(NoticeRule.waits(for: ["a"], known: ["a"], isPlaced: false, age: 0.1), "an old one comes back")
        #expect(NoticeRule.waits(for: ["b", "c"], known: [], isPlaced: false, age: 0.1), "new ones come one by one")
        #expect(!NoticeRule.waits(for: ["a"], known: ["a"], isPlaced: false, age: 0.5))
    }
    @Test func aNewBannerNeverWaits() {
        #expect(!NoticeRule.waits(for: ["b"], known: ["a"], isPlaced: false, age: 0))
        #expect(!NoticeRule.waits(for: ["a", "b"], known: ["a"], isPlaced: true, age: 0), "one is above the bar already")
    }
    @Test func anEmptyWindowIsLeftAlone() { #expect(place(window, []) == nil) }
}

struct CornerTests {
    let corner = PointerGuard(displays: [CGRect(x: 0, y: 0, width: 2560, height: 1080)], rightCornerOpen: true)
    @Test func theTopBarStaysHiddenWhileThePointerIsInAHotCorner() {
        #expect(corner.isOnlyForCorner(CGPoint(x: 2559, y: 0), optionHeld: false))
        #expect(!corner.isOnlyForCorner(CGPoint(x: 2559, y: 0), optionHeld: true), "Option is the way to the real top bar")
        #expect(!corner.isOnlyForCorner(CGPoint(x: 900, y: 0), optionHeld: false))
        #expect(!corner.isOnlyForCorner(CGPoint(x: 2559, y: 30), optionHeld: false))
        #expect(!PointerGuard(displays: corner.displays).isOnlyForCorner(CGPoint(x: 2559, y: 0), optionHeld: false))
    }
}
