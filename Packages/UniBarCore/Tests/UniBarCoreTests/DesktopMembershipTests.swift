import Testing
@testable import UniBarCore

struct DesktopMembershipTests {
    private let places = [
        1: WindowPlace(space: 1, display: 11, desktop: 1),
        2: WindowPlace(space: 2, display: 11, desktop: 2),
        3: WindowPlace(space: 3, display: 12, desktop: 1),
    ]

    private func window(_ id: Int, here: Bool = false) -> OtherWindow {
        var row = OtherWindow(id: id, title: "", app: "Editor", place: places[here ? 1 : 2]!, file: nil)
        row.isHere = here
        return row
    }

    @Test func cachedAndInvisibleHelpersLeaveDesktopTwoEmpty() {
        let rows = OtherWindows.byDesktop([window(7, here: true), window(8)],
                                          memberships: [7: [1], 8: [1, 2], 9: [2]],
                                          places: places, showing: [1, 3])
        #expect(rows[1]?.map(\.id) == [7])
        #expect(rows[2] == nil)
    }

    @Test func remoteWindowsSurviveAndDuplicatesDuringSwitchesCountOnce() {
        let rows = OtherWindows.byDesktop([window(7, here: true), window(7), window(8), window(9)],
                                          memberships: [7: [1], 8: [2, 2], 9: [3]],
                                          places: places, showing: [1, 3])
        #expect(rows[1]?.map(\.id) == [7])
        #expect(rows[2]?.map(\.id) == [8])
        #expect(rows[3] == nil)
    }

    @Test func minimizedAndSharedWindowsKeepTheirRealHomes() {
        var minimized = window(8, here: true)
        minimized.isMinimized = true
        let rows = OtherWindows.byDesktop([window(7, here: true), minimized],
                                          memberships: [7: [1, 2, 4], 8: [1]],
                                          places: places, showing: [1, 3])
        #expect(rows[1]?.map(\.id) == [7, 8])
        #expect(rows[2]?.first?.place == places[2])
        #expect(rows[4] == nil)
    }
}
