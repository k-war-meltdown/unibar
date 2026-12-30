import Testing
import UniBarCore

struct BrowserTabsTests {
    typealias Element = BrowserTabs.Element<Int>

    @Test func hoverShowsAllTabsEvenWithoutBrowserThumbnails() {
        #expect(BrowserTabs.showGallery(count: 2, hover: true, hasPictures: false))
        #expect(BrowserTabs.showGallery(count: 5, hover: true, hasPictures: true))
        #expect(!BrowserTabs.showGallery(count: 1, hover: true, hasPictures: false))
        #expect(!BrowserTabs.showGallery(count: 3, hover: false, hasPictures: false))
        #expect(BrowserTabs.showGallery(count: 5, hover: false, hasPictures: true))
    }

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

    @Test func unreadableSiblingDoesNotBlockSafariStrip() {
        let tree: [Int: Element] = [
            0: Element(role: "AXWindow", children: [1, 2]),
            2: Element(role: "AXToolbar", children: [3]),
            3: Element(role: "AXGroup", subrole: "AXTabBar", children: [4, 5, 6]),
            4: Element(role: "AXRadioButton"),
            5: Element(role: "AXButton"),
            6: Element(role: "AXRadioButton"),
        ]
        let result = BrowserTabs.find(in: 0) { tree[$0] }
        #expect(result?.strip == 3)
        #expect(result?.tabs == [4, 6])
    }

    @Test func chromeStripDoesNotCountOrdinaryRadioGroupsOrPageTabs() {
        let tree: [Int: Element] = [
            0: Element(role: "AXWindow", children: [1, 2, 3]),
            1: Element(role: "AXRadioGroup", children: [4]),
            2: Element(role: "AXWebArea", tabs: [8], children: [8]),
            3: Element(role: "AXTabList", children: [5, 6, 7]),
            4: Element(role: "AXRadioButton"),
            5: Element(role: "AXTab"),
            6: Element(role: "AXButton"),
            7: Element(role: "AXTabButton"),
        ]
        let result = BrowserTabs.find(in: 0) {
            #expect($0 != 8)
            return tree[$0]
        }
        #expect(result?.tabs == [5, 7])
    }

    @Test func brokenStripNeverReturnsPartialCount() {
        let tree = [0: Element(role: "AXTabGroup", children: [1, 2]), 1: Element(role: "AXRadioButton")]
        #expect(BrowserTabs.find(in: 0) { tree[$0] } == nil)
    }

    @Test func wideUnrelatedTreesHaveBoundedReads() {
        var reads = 0
        let result = BrowserTabs.find(in: 0) { node in
            reads += 1
            return node == 0 ? Element(role: "AXWindow", children: Array(1...5000)) : Element(role: "AXButton")
        }
        #expect(result == nil)
        #expect(reads <= 385)
    }

    @Test func incompleteWindowsNeverShowAPartialTotal() {
        #expect(BrowserTabs.total([]) == nil)
        #expect(BrowserTabs.total([1, nil]) == nil)
        #expect(BrowserTabs.total([0]) == nil)
        #expect(BrowserTabs.find(in: 0) { _ in Element(role: "AXGroup", children: [0]) } == nil)
        #expect(BrowserTabs.find(in: 0) { _ in Element(role: "AXWebArea", tabs: [1, 2]) } == nil)
    }
}
