import Foundation
import Testing
@testable import UniBarCore

struct ClockTextTests {
    let moment = Date(timeIntervalSince1970: 1_798_155_245)     // 24 December 2026, 23:34:05 UTC
    let utc = TimeZone(identifier: "UTC")!
    func text(_ clock: ClockText, compact: Bool = false) -> String {
        clock.text(moment, compact: compact, locale: Locale(identifier: "en_US_POSIX"), timeZone: utc)
    }
    @Test func looksLikeTheUsersClock() { #expect(text(ClockText()) == "Thu 24 Dec  23:34") }
    @Test func otherForms() {
        var clock = ClockText()
        #expect(text(clock, compact: true) == "23:34")
        clock.seconds = true
        #expect(text(clock, compact: true) == "23:34:05")
        clock.seconds = false; clock.twelveHour = true
        #expect(text(clock, compact: true) == "11:34 PM")
    }
}

struct LoadMathTests {
    @Test func normalRestartedAndTooFast() {
        #expect(LoadMath.percent(busy: (100, 150), total: (1000, 1200)) == 25)
        #expect(LoadMath.percent(busy: (100, 50), total: (1000, 1200)) == 0)
        #expect(LoadMath.percent(busy: (100, 100), total: (1000, 1000)) == 0)
        #expect(LoadMath.rate(old: 1000, new: 3000, seconds: 2) == 1000)
        #expect(LoadMath.rate(old: 3000, new: 10, seconds: 2) == 0)
        #expect(LoadMath.rate(old: 1, new: 2, seconds: 0) == 0)
    }
}

struct FileOrderTests {
    func file(_ name: String, _ added: Double, _ kind: String) -> FileEntry {
        FileEntry(url: URL(filePath: "/x/\(name)"), name: name, added: Date(timeIntervalSince1970: added), kind: kind, isFolder: false)
    }
    @Test func threeOrders() {
        let files = [file("file 10", 1, "b"), file("file 2", 3, "b"), file("apple", 1, "a")]
        #expect(FileOrder.name.sort(files).map(\.name) == ["apple", "file 2", "file 10"])
        #expect(FileOrder.added.sort(files).map(\.name) == ["file 2", "apple", "file 10"])
        #expect(FileOrder.kind.sort(files).map(\.name) == ["apple", "file 2", "file 10"])
    }
}

struct SharedEdgeTests {
    let left = CGRect(x: 8, y: 8, width: 1268, height: 1008), right = CGRect(x: 1284, y: 8, width: 1268, height: 1008)
    @Test func theNeighborFollows() {
        let wider = CGRect(x: 8, y: 8, width: 1500, height: 1008)
        #expect(SharedEdge.follow(neighbor: right, old: left, new: wider, gap: 8) == CGRect(x: 1516, y: 8, width: 1036, height: 1008))
        let narrower = CGRect(x: 1400, y: 8, width: 1152, height: 1008)
        #expect(SharedEdge.follow(neighbor: left, old: right, new: narrower, gap: 8) == CGRect(x: 8, y: 8, width: 1384, height: 1008))
    }
    @Test func otherEdgesDoNotMoveIt() {
        #expect(SharedEdge.follow(neighbor: right, old: left, new: CGRect(x: 8, y: 50, width: 1268, height: 966), gap: 8) == nil)
    }
}

struct CompactOrderTests {
    @Test func theUsersOrderWins() {
        #expect(CompactStep.steps(trayLevels: 10, windowLevels: 5, menuLevels: 6, custom: [.clock, .menus]).map(\.id) == [.clock, .menus])
        #expect(CompactStep.steps(trayLevels: 10, windowLevels: 5, menuLevels: 6).last?.id == .menus)
    }
}
