import Foundation
import Testing
@testable import UniBarCore

struct WorkTrackerTests {
    let start = Date(timeIntervalSince1970: 1_798_200_000)
    func at(_ minutes: Double) -> Date { start.addingTimeInterval(minutes * 60) }
    func seen(_ path: String, _ identity: String? = nil) -> SeenFile { SeenFile(path: path, app: "edit", identity: identity) }

    @Test func aUseLastsAsLongAsItsWindowIsInFront() {
        var tracker = WorkTracker()
        #expect(tracker.activate(1, at: at(0)) == nil)
        #expect(tracker.read(1, .file(seen("/a")), hasNewTitle: false, at: at(0.1)).isEmpty)
        let left = tracker.activate(2, at: at(10))
        #expect(left?.end(.file(seen("/a"))) == [WorkSpan(seen("/a"), at(0), at(10))])
    }
    @Test func aFileOpenedAfterAWebPageGetsOnlyItsOwnTime() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        _ = tracker.read(1, .noFile, hasNewTitle: false, at: at(0))
        _ = tracker.read(1, .file(seen("/a.pdf")), hasNewTitle: true, at: at(40))
        #expect(tracker.activate(2, at: at(41))?.end(.file(seen("/a.pdf"))) == [WorkSpan(seen("/a.pdf"), at(40), at(41))])
    }
    @Test func aBusyAppDoesNotEndAUse() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        #expect(tracker.read(1, .noAnswer, hasNewTitle: false, at: at(0)).isEmpty)
        _ = tracker.read(1, .file(seen("/a")), hasNewTitle: false, at: at(1))
        #expect(tracker.read(1, .noAnswer, hasNewTitle: true, at: at(5)).isEmpty)
        #expect(tracker.activate(nil, at: at(9))?.end(.noAnswer) == [WorkSpan(seen("/a"), at(0), at(9))])
    }
    @Test func anotherFileUnderTheSameTitleIsSplitWhereTheFirstWasLastSeen() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        _ = tracker.read(1, .file(seen("/a/index.ts")), hasNewTitle: false, at: at(0))
        _ = tracker.read(1, .file(seen("/a/index.ts")), hasNewTitle: false, at: at(3))
        // Nothing told about the change. It shows when the window is asked for the last time.
        let left = tracker.activate(2, at: at(60))
        #expect(left?.end(.file(seen("/b/index.ts"))) == [WorkSpan(seen("/a/index.ts"), at(0), at(3)), WorkSpan(seen("/b/index.ts"), at(3), at(60))])
    }
    @Test func aNewTitleTellsWhenTheFileChanged() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        _ = tracker.read(1, .file(seen("/a")), hasNewTitle: false, at: at(0))
        #expect(tracker.read(1, .file(seen("/b")), hasNewTitle: true, at: at(20)) == [WorkSpan(seen("/a"), at(0), at(20))])
        #expect(tracker.path == "/b")
        #expect(tracker.stop(at: at(30)) == [WorkSpan(seen("/b"), at(20), at(30))])
        #expect(tracker.path == nil)
    }
    @Test func windowsInTheBackgroundDoNotCount() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        #expect(tracker.read(2, .file(seen("/b")), hasNewTitle: true, at: at(1)).isEmpty)
        #expect(tracker.stop(at: at(9)).isEmpty)
    }
    @Test func aSavedFileKeepsItsNewIdentity() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        _ = tracker.read(1, .file(seen("/a", "disk-1")), hasNewTitle: false, at: at(0))
        tracker.saved("/a", identity: "disk-2")
        tracker.saved("/a", identity: nil)               // it is gone for a moment while it is renamed
        tracker.saved("/other", identity: "disk-9")
        #expect(tracker.stop(at: at(5)) == [WorkSpan(seen("/a", "disk-2"), at(0), at(5))])
    }
    @Test func workGoesOnAfterAnUnlock() {
        var tracker = WorkTracker()
        _ = tracker.activate(1, at: at(0))
        _ = tracker.read(1, .file(seen("/a")), hasNewTitle: false, at: at(0))
        _ = tracker.stop(at: at(5))
        _ = tracker.activate(1, at: at(60))              // the same window as before
        _ = tracker.read(1, .file(seen("/a")), hasNewTitle: false, at: at(60))
        #expect(tracker.stop(at: at(70)) == [WorkSpan(seen("/a"), at(60), at(70))])
    }
}
