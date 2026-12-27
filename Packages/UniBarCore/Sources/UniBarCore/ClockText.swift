import Foundation

/// The clock's text, following the choices in System Settings.
public struct ClockText: Equatable, Sendable {
    public var weekday = true
    public var date = true
    public var seconds = false
    public var twelveHour = false
    public var amPm = true
    public init() {}

    /// The date can be empty.
    public func parts(_ moment: Date, compact: Bool, locale: Locale = .current, timeZone: TimeZone = .current) -> (date: String, time: String) {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        var time = twelveHour ? "h:mm" : "HH:mm"
        if seconds { time += ":ss" }
        if twelveHour && amPm { time += " a" }
        formatter.dateFormat = time
        let day = compact ? [] : [weekday ? "EEE" : nil, date ? "d MMM" : nil].compactMap { $0 }, clock = formatter.string(from: moment)
        guard !day.isEmpty else { return ("", clock) }
        formatter.dateFormat = day.joined(separator: " ")
        return (formatter.string(from: moment), clock)
    }

    public func text(_ moment: Date, compact: Bool, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let parts = parts(moment, compact: compact, locale: locale, timeZone: timeZone)
        return parts.date.isEmpty ? parts.time : parts.date + "  " + parts.time
    }
}
