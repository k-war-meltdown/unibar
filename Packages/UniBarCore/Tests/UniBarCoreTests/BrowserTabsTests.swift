import Testing
import UniBarCore

struct BrowserTabsTests {
    typealias Element = BrowserTabs.Element<Int>

    @Test func safariStripIgnoresWebContentAndButtons() {
        let tree: [Int: Element] = [
            0: Element(role: "AXWindow", children: [1, 2]),
            1: Element(role: "AXWebArea", children: [6]),
            2: Element(role: "AXOpaqueProviderGroup", children: [3, 4, 5]),
            3: Element(role: "AXRadioButton", subrole: "AXTabButton"),
            4: Element(role: "AXButton"),
            5: Element(role: "AXRadioButton", subrole: "AXTabButton"),
        ]
        let result = BrowserTabs.find(in: 0) { node in
            #expect(node != 6)
            return tree[node]
        }
        #expect(result?.tabs == [3, 5])
    }

    @Test func firefoxUsesTabListInBrowserOrder() {
        let strip = Element(role: "AXTabGroup", tabs: [4, 2, 1], children: [1, 2, 3, 4])
        #expect(BrowserTabs.find(in: 0) { _ in strip }?.tabs == [4, 2, 1])
    }

    @Test func largeChromiumStripRetainsEveryIdentity() {
        let ids = Array(1...1500)
        let result = BrowserTabs.find(in: 0) {
            $0 == 0 ? Element(role: "AXTabGroup", children: ids) : Element(role: "AXRadioButton", subrole: "AXTabButton")
        }
        #expect(result?.tabs == ids)
        #expect(BrowserTabs.total([1500, 7]) == 1507)
        #expect(BrowserTabs.badge(1507) == "99+")
        #expect(BrowserTabs.label(1507) == "1507 tabs")
        #expect(BrowserTabs.label(1) == "1 tab")
    }

    @Test func incompleteWindowsNeverShowAPartialTotal() {
        #expect(BrowserTabs.total([]) == nil)
        #expect(BrowserTabs.total([1, nil]) == nil)
        #expect(BrowserTabs.total([0]) == nil)
        #expect(BrowserTabs.find(in: 0) { _ in Element(role: "AXGroup", children: [0]) } == nil)
        #expect(BrowserTabs.find(in: 0) { _ in Element(role: "AXWebArea", tabs: [1, 2]) } == nil)
    }
}
