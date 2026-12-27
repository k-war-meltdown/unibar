import Foundation

/// A month aligned to the user's first weekday. Empty cells complete the first and last weeks.
public struct CalendarMonth: Sendable {
    public let days: [Date?]
    public let weekdays: [String]
    private let calendar: Calendar
    private let selection: Date

    public init(_ selection: Date, calendar: Calendar = .current) {
        self.calendar = calendar
        self.selection = selection
        let first = calendar.dateInterval(of: .month, for: selection)?.start ?? selection
        let empty = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: selection)?.count ?? 0
        days = (0..<(empty + count + 6) / 7 * 7).map { index in
            guard (empty..<(empty + count)).contains(index) else { return nil }
            return calendar.date(byAdding: .day, value: index - empty, to: first)
        }
        let names = calendar.veryShortStandaloneWeekdaySymbols
        weekdays = names.indices.map { names[($0 + calendar.firstWeekday - 1) % names.count] }
    }

    /// Calendar arithmetic clips the 31st to the last valid day in a shorter month.
    public func moving(by months: Int) -> Date {
        calendar.date(byAdding: .month, value: months, to: selection) ?? selection
    }
}
