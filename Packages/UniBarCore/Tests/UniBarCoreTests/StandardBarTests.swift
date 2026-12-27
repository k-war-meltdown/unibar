import Foundation
import Testing
@testable import UniBarCore

/// The bar a new user gets, and which buttons react to the pointer.
struct StandardBarTests {
    let standard = UniBarSettings()

    @Test func aNewBarIsMediumAndFollowsTheColorsOfMacOS() {
        #expect(standard.size == .medium)
        #expect(standard.look == .automatic)
        #expect(standard.tint == .none)
    }
    @Test func aNewBarRunsFromEdgeToEdgeWithSquareCorners() {
        #expect(standard.edgeToEdge)
        #expect(BarStyle.corner(roundness: standard.roundness, height: 44) == 0)
    }
    @Test func aNewBarShowsAppNamesAndPreviews() {
        #expect(standard.titles == .app)
        #expect(standard.windowButtons == .off, "only window buttons have a name next to the icon")
        #expect(standard.previews)
        #expect(standard.hoverShows == .previews)
    }
    @Test func choicesInAnOlderFileStay() throws {
        let f = SettingsFile(url: FileManager.default.temporaryDirectory.appending(path: "unibar-\(UUID())/settings.json"))
        try f.save(standard)
        try Data(#"{"edgeToEdge":false,"roundness":0.72,"titles":"window","windowButtons":"on"}"#.utf8).write(to: f.url)
        let loaded = f.load()
        #expect(!loaded.edgeToEdge && loaded.roundness == 0.72 && loaded.titles == .window && loaded.windowButtons == .on)
    }

    @Test(arguments: HoverEffect.allCases, [true, false]) func openAppsNeverReactToThePointer(chosen: HoverEffect, rowHasNames: Bool) {
        #expect(HoverRule.effect(chosen, isOpen: true, rowHasNames: rowHasNames) == .none)
    }
    @Test func closedAppsDoWhatTheUserChose() {
        for chosen in HoverEffect.allCases { #expect(HoverRule.effect(chosen, isOpen: false, rowHasNames: false) == chosen) }
    }
    @Test func nextToNamesClosedAppsAreLiftedInsteadOfGrowing() {
        #expect(HoverRule.effect(.magnify, isOpen: false, rowHasNames: true) == .lift)
        #expect(HoverRule.effect(.highlight, isOpen: false, rowHasNames: true) == .highlight)
        #expect(HoverRule.effect(.none, isOpen: false, rowHasNames: true) == .none)
    }

    /// Three open apps, then five closed ones.
    let row = (0..<8).map { Double($0) * 44 ... Double($0 + 1) * 44 }
    @Test func openAppsKeepTheirSizeAndMoveAsOneBlock() {
        let lens = Lens(most: 1.6, reach: 110, still: 132)
        for pointer in stride(from: 132.0, through: 352, by: 5) {
            let open = row.prefix(3).map { lens.place(of: $0, pointer: pointer) }
            let pushed = zip(open, row).map { $1.lowerBound - $0.lowerBound }
            #expect(open.allSatisfy { abs($0.upperBound - $0.lowerBound - 44) < 0.001 })
            #expect(row.prefix(3).allSatisfy { lens.scale(of: $0, pointer: pointer) == 1 })
            #expect(pushed.allSatisfy { abs($0 - pushed[0]) < 0.001 && $0 >= 0 })
            #expect(abs(open[2].upperBound - lens.place(of: row[3], pointer: pointer).lowerBound) < 0.001, "no gap and no overlap")
        }
    }
    @Test func closedAppsStillGrowNextToOpenOnes() {
        let lens = Lens(most: 1.6, reach: 110, still: 132)
        #expect(lens.scale(of: row[3], pointer: 154) > 1.5)
        #expect(lens.move(132, pointer: 132) == 132)
    }
    @Test func aWeakerLensKeepsTheOpenAppsStill() { #expect(Lens(most: 1.6, reach: 110, still: 132).fitting(room: 10).still == 132) }
}
