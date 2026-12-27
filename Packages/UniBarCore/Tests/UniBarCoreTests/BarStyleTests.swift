import Testing
@testable import UniBarCore

struct BarStyleTests {
    @Test func theBackgroundRunsFromSeeThroughToSolid() {
        #expect(BarStyle.fill(background: 0) == 0)
        #expect(BarStyle.fill(background: 1) == 1)
        #expect(BarStyle.fill(background: 0.5) > 0.3 && BarStyle.fill(background: 0.5) < 0.7)
        #expect(BarStyle.fill(background: 7) == 1 && BarStyle.fill(background: -1) == 0)
    }
    @Test func aFlatBarHasNoLightOrShade() {
        let flat = BarStyle.light(depth: 0), deep = BarStyle.light(depth: 1)
        #expect(flat.edge == 0 && flat.gloss == 0 && flat.shade == 0)
        #expect(deep.edge > 0.3 && deep.gloss > 0 && deep.shade > 0)
    }
    @Test func cornersRunFromSquareToRound() {
        #expect(BarStyle.corner(roundness: 0, height: 44) == 0)
        #expect(BarStyle.corner(roundness: 1, height: 44) == 22)
        #expect(BarStyle.inner(corner: 16, inset: 4) == 12 && BarStyle.inner(corner: 3, inset: 4) == 3)
    }
    @Test func everyReadyStyleIsDifferentAndCanBeRecognized() {
        var s = UniBarSettings()
        for ready in ReadyStyle.allCases {
            ready.apply(to: &s)
            #expect(ReadyStyle.allCases.filter { $0.matches(s) } == [ready])
        }
        #expect(ReadyStyle.native.matches(UniBarSettings()))
    }
}
