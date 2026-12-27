import AppKit
import EventKit
import Observation
import SwiftUI
import UniBarCore

/// One event of the user's calendars, as the clock's popover shows it.
struct CalendarEvent: Sendable, Identifiable, Equatable {
    var id: Int
    var title: String
    var start: Date
    var isAllDay: Bool
    var color: Color
}

/// Reads the calendars away from the main thread.
private actor CalendarReader {
    private let store = EKEventStore()

    func ask() async -> Bool {
        let given = await withCheckedContinuation { answer in
            store.requestFullAccessToEvents { @Sendable granted, _ in answer.resume(returning: granted) }
        }
        if given { store.reset() }
        return given
    }

    func events(on day: DateInterval?) -> [CalendarEvent] {
        let now = Date.now
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        let start = day?.start ?? now
        let end = day?.end ?? now.addingTimeInterval(60 * 24 * 3600)
        let search = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let found = store.events(matching: search).filter { event in
            event.startDate < end && (event.endDate > start || event.startDate >= start)
        }.sorted { $0.startDate < $1.startDate }.prefix(day == nil ? 5 : Int.max)
        return found.enumerated().map { index, event in
            CalendarEvent(id: index, title: event.title ?? "Event", start: event.startDate, isAllDay: event.isAllDay,
                          color: event.calendar.map { Color(nsColor: $0.color) } ?? .accentColor)
        }
    }
}

/// The time, in the form the user chose in System Settings.
@MainActor @Observable final class ClockStore {
    private(set) var now = Date.now
    private(set) var style = ClockText()
    private(set) var calendarRevision = 0
    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    @ObservationIgnored private var ticking: Task<Void, Never>?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var reader: CalendarReader?

    func text(compact: Bool) -> String { style.text(now, compact: compact) }
    func parts(compact: Bool) -> (date: String, time: String) { style.parts(now, compact: compact) }

    func start() {
        stop()
        let center = NotificationCenter.default
        listen(center, .NSSystemClockDidChange) { $0.restart() }
        listen(center, .NSSystemTimeZoneDidChange) { NSTimeZone.resetSystemTimeZone(); $0.restart() }
        listen(center, NSLocale.currentLocaleDidChangeNotification) { $0.restart() }
        listen(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification) { $0.restart() }
        listen(center, .EKEventStoreChanged) { $0.calendarRevision &+= 1 }
        restart()
    }

    func stop() {
        ticking?.cancel()
        ticking = nil
        observers.forEach { $0.0.removeObserver($0.1) }
        observers = []
    }

    private func listen(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (ClockStore) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }))
    }

    private func restart() {
        readStyle()
        now = .now
        ticking?.cancel()
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                guard let next = self?.nextTick() else { return }
                try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow)), tolerance: .zero)
                if Task.isCancelled { return }
                self?.tick(next)
            }
        }
    }

    /// The next full minute, or the next full second when seconds are shown.
    private func nextTick() -> Date {
        let step = style.seconds ? 1.0 : 60.0
        return Date(timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / step).rounded(.down) * step + step)
    }

    private func tick(_ planned: Date) {
        now = max(.now, planned)
        if Int(planned.timeIntervalSinceReferenceDate) % 60 == 0 { readStyle() }
    }

    private func readStyle() {
        let domain = "com.apple.menuextra.clock" as CFString
        CFPreferencesAppSynchronize(domain)
        func value(_ key: String) -> CFPropertyList? { CFPreferencesCopyAppValue(key as CFString, domain) }
        var new = ClockText()
        new.weekday = value("ShowDayOfWeek") as? Bool ?? true
        new.date = value("ShowDate") as? Int != 2       // 0 when there is room, 1 always, 2 never
        new.amPm = value("ShowAMPM") as? Bool ?? true
        new.seconds = value("ShowSeconds") as? Bool ?? false
        new.twelveHour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") ?? false
        if new != style { style = new }
    }

    // MARK: Events

    /// The open popover owns the results so closed popovers never trigger calendar queries.
    func events(on day: DateInterval?) async -> [CalendarEvent] {
        access = EKEventStore.authorizationStatus(for: .event)
        guard access == .fullAccess else { return [] }
        let reader = reader ?? CalendarReader()
        self.reader = reader
        return await reader.events(on: day)
    }

    /// Lets macOS ask the user. Called only from the button that explains why.
    func askForEvents() async {
        let reader = reader ?? CalendarReader()
        self.reader = reader
        _ = await reader.ask()
        access = EKEventStore.authorizationStatus(for: .event)
        calendarRevision &+= 1
    }
}
