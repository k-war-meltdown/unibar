import Testing
@testable import UniBarCore

struct SpacePlanTests {
    let steps: [CompactStep] = [.init(.windows, to: 1), .init(.media, to: 1), .init(.tray, to: 9), .init(.clock, to: 1), .init(.menus, to: 9)]
    func plan(menus: Int) -> SpacePlan {
        SpacePlan(sections: [
            .init(id: .menus, widths: SpacePlan.folding(Array(repeating: 60, count: menus), keep: 2, more: 32)),
            .init(id: .windows, widths: [720, 176]),
            .init(id: .media, widths: [160, 36]),
            .init(id: .tray, widths: SpacePlan.folding(Array(repeating: 28, count: 15), keep: 5, more: 28)),
            .init(id: .clock, widths: [150, 56]),
        ], gap: 8, steps: steps)
    }

    @Test func aWideBarShowsEverything() { #expect(plan(menus: 7).next(from: nil, width: 2544) == 0) }

    @Test func manyMenusCompactTheOthersFirst() {
        let p = plan(menus: 14), stop = p.stops[p.next(from: nil, width: 1500)]
        #expect(stop[.menus] == 0)
        #expect(stop[.windows] == 1)
    }
    @Test func menusFoldOnlyAfterEverythingElse() {
        let p = plan(menus: 20), stop = p.stops[p.next(from: nil, width: 1000)]
        #expect(stop[.windows] == 1 && stop[.media] == 1 && stop[.clock] == 1 && stop[.menus]! > 0)
    }
    @Test func theBarNeverGetsWiderWhileCompacting() {
        for menus in 1...30 {
            let totals = plan(menus: menus).totals
            #expect(zip(totals, totals.dropFirst()).allSatisfy { $0 >= $1 })
        }
    }
    @Test func smallChangesDoNotFlicker() {
        let p = plan(menus: 9)
        for width in stride(from: 700.0, through: 2000, by: 7) {
            var stop = p.next(from: nil, width: width), changes = 0
            for i in 0..<20 {
                let new = p.next(from: stop, width: width + (i.isMultiple(of: 2) ? 10 : 0))
                if new != stop { changes += 1 }
                stop = new
            }
            #expect(changes <= 1)
        }
    }
    @Test func nothingMovesWhileLocked() { #expect(plan(menus: 9).next(from: 0, width: 300, locked: true) == 0) }
    @Test func aBarThatIsTooSmallUsesTheMostCompactStop() {
        let p = plan(menus: 9)
        #expect(p.next(from: nil, width: 10) == p.stops.count - 1)
    }
}
