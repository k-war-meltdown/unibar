import Testing
@testable import UniBarCore

struct LensTests {
    let lens = Lens(most: 1.6, reach: 110)
    let row = (0..<10).map { Double($0) * 44 ... Double($0 + 1) * 44 }

    @Test func theSpotUnderThePointerNeverMoves() {
        for pointer in stride(from: 0.0, through: 440, by: 7) { #expect(lens.move(pointer, pointer: pointer) == pointer) }
    }
    @Test func theIconUnderThePointerIsLargest() {
        let sizes = row.map { lens.scale(of: $0, pointer: 198) }
        #expect(sizes.max() == sizes[4])
        #expect(sizes[4] > 1.5 && sizes[4] <= 1.6)
        #expect(sizes[3] == sizes[5] && sizes[3] > 1 && sizes[3] < sizes[4])
        #expect(sizes[0] == 1 && sizes[9] == 1)
    }
    @Test func iconsPushEachOtherAndNeverOverlap() {
        for pointer in stride(from: 0.0, through: 440, by: 11) {
            let places = row.map { lens.place(of: $0, pointer: pointer) }
            for (a, b) in zip(places, places.dropFirst()) { #expect(abs(a.upperBound - b.lowerBound) < 0.001) }
        }
    }
    @Test func withoutAnAmountNothingChanges() {
        #expect(row.map { lens.place(of: $0, pointer: 100, amount: 0) } == row)
    }
    @Test func aSmallMoveOfThePointerIsASmallChange() {
        for pointer in stride(from: 0.0, through: 440, by: 3) {
            for item in row { #expect(abs(lens.scale(of: item, pointer: pointer) - lens.scale(of: item, pointer: pointer + 1)) < 0.02) }
        }
    }
    @Test func theRowNeverNeedsMoreRoomThanThereIs() {
        let tight = lens.fitting(room: 10)
        #expect(tight.move(440, pointer: 220) - 440 <= 10.001)
        #expect(lens.fitting(room: 500) == lens)
        #expect(lens.fitting(room: -5).most == 1)
    }
}
