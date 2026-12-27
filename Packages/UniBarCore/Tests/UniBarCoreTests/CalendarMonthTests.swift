import Foundation
import Testing
@testable import UniBarCore

struct CalendarMonthTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test func leapMonthAndYearBoundaries() {
        let january = CalendarMonth(date(2024, 1, 31), calendar: calendar)
        #expect(january.moving(by: 1) == date(2024, 2, 29))
        #expect(january.moving(by: -1) == date(2023, 12, 31))
        let february = CalendarMonth(date(2023, 1, 31), calendar: calendar)
        #expect(february.moving(by: 1) == date(2023, 2, 28))
    }

    @Test func firstWeekdayAndDaylightSaving() {
        let march = CalendarMonth(date(2024, 3, 12), calendar: calendar)
        #expect(march.days.count == 35)
        #expect(march.days[4] == date(2024, 3, 1))
        #expect(march.days.compactMap { $0 } == (1...31).map { date(2024, 3, $0) })
        var sunday = calendar
        sunday.firstWeekday = 1
        let other = CalendarMonth(date(2024, 3, 12), calendar: sunday)
        #expect(other.days.count == 42)
        #expect(other.days[5] == date(2024, 3, 1))
        #expect(other.weekdays[1] == march.weekdays[0])
    }
}
