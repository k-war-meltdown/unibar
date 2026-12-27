import Testing
@testable import UniBarCore

/// Findings of a review.
struct PolishTests {
    // Dragging a pinned app. Finder, A and C are open; B and D are closed and behind the three dots.
    let pins = ["Finder", "A", "B", "C", "D"]
    private func moved(_ id: String, _ pins: [String], to pointer: Double, _ middles: [String: Double]) -> [String] {
        let steps = PinOrder.steps(moving: id, in: pins, pointer: pointer, middles: middles)
        var ids = pins
        let from = ids.firstIndex(of: id)!
        ids.remove(at: from)
        ids.insert(id, at: from + steps)
        return ids
    }
    @Test func aPinnedAppGoesPastItsVisibleNeighbor() {
        #expect(moved("A", ["Finder", "A", "B", "C"], to: 130, ["Finder": 20, "C": 110]) == ["Finder", "B", "C", "A"])
        #expect(moved("D", pins, to: 200, ["B": 220]) == ["Finder", "A", "D", "B", "C"])
        #expect(moved("C", pins, to: 50, ["Finder": 20, "A": 64]) == ["Finder", "C", "A", "B", "D"])
    }
    @Test func aDragThatPassesNobodyChangesNothing() {
        #expect(PinOrder.steps(moving: "A", in: pins, pointer: 90, middles: ["Finder": 20, "C": 110]) == 0)
        #expect(PinOrder.steps(moving: "A", in: pins, pointer: 900, middles: [:]) == 0)
        #expect(PinOrder.steps(moving: "X", in: pins, pointer: 90, middles: ["A": 10]) == 0)
    }

    // Swiping over the desktop numbers.
    @Test func oneSwipeIsOneDesktop() {
        var scroll = DesktopScroll()
        var steps = [scroll.add(0, isPrecise: true, began: true, hasPhase: true, at: 0)]
        for i in 1...20 { steps.append(scroll.add(12, isPrecise: true, began: false, hasPhase: true, at: Double(i) * 0.016)) }
        #expect(steps.compactMap(\.self) == [-1])
        _ = scroll.add(0, isPrecise: true, began: true, hasPhase: true, at: 0.4)
        #expect(scroll.add(-40, isPrecise: true, began: false, hasPhase: true, at: 0.41) == 1, "the next swipe counts again")
    }
    @Test func eachClickOfAWheelIsOneDesktop() {
        var scroll = DesktopScroll()
        #expect((0..<3).map { scroll.add(1, isPrecise: false, began: false, hasPhase: false, at: Double($0) * 0.1) } == [-1, -1, -1])
    }
    @Test func preciseWheelsWithoutPhasesKeepWorking() {
        var scroll = DesktopScroll()
        #expect(scroll.add(35, isPrecise: true, began: false, hasPhase: false, at: 0) == -1)
        #expect(scroll.add(35, isPrecise: true, began: false, hasPhase: false, at: 0.1) == -1)
        #expect(scroll.add(20, isPrecise: true, began: false, hasPhase: false, at: 1) == nil)
        #expect(scroll.add(20, isPrecise: true, began: false, hasPhase: false, at: 2) == nil, "a long pause forgets the rest")
    }
}
