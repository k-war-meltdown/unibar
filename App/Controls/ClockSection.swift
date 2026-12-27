import SwiftUI
import UniBarCore

/// The clock at the end of the bar.
struct ClockSection: View {
    let app: AppState
    let prefix: String
    let compact: Bool

    static func width(_ app: AppState, compact: Bool) -> CGFloat {
        let parts = app.clock.parts(compact: compact)
        return Metrics.width(parts.time, strong: true) + (parts.date.isEmpty ? 0 : Metrics.width(parts.date) + 7) + 16
    }

    var body: some View {
        let text = app.clock.text(compact: compact), parts = app.clock.parts(compact: compact)
        BarItem(id: "\(prefix)clock", label: "Clock", value: text, hint: app.clock.now.formatted(date: .complete, time: .omitted),
                width: Self.width(app, compact: compact), height: app.settings.metrics.itemHeight,
                actions: ItemActions(click: { anchor in
                    PopoverCenter.shared.toggle("\(prefix)clock", from: anchor) { ClockPage(app: app) }
                }, secondary: { ItemMenu.clock(app, above: $0) })) {
            HStack(spacing: 7) {
                if !parts.date.isEmpty { Text(parts.date).font(Font(Metrics.digitFont)).opacity(BarStyle.quiet) }
                Text(parts.time).font(Font(Metrics.strongFont))
            }
            .lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

/// The default agenda shows upcoming events. Selecting a date shows its whole day instead.
struct ClockPage: View {
    let app: AppState
    @State private var selection: Date?
    @State private var events: [CalendarEvent] = []
    @State private var loadedDay: DateInterval?

    private struct Query: Equatable {
        let day: DateInterval?
        let revision: Int
        let minute: Int
    }

    var body: some View {
        let now = app.clock.now, current = selection ?? now
        let grid = CalendarMonth(current)
        let day = selection.flatMap { Calendar.current.dateInterval(of: .day, for: $0) }
        let query = Query(day: day, revision: app.clock.calendarRevision, minute: Int(now.timeIntervalSinceReferenceDate / 60))
        PopoverPage(title: current.formatted(.dateTime.month(.wide).year()), width: 316) {
            month(grid, current: current, now: now)
            PopoverLine()
            agenda(day)
            PopoverLine()
            PopoverRow("Notification Center", symbol: "bell") { NativeControls.notificationCenter(app) }
        } end: {
            HStack(spacing: 4) {
                monthButton("Previous Month", symbol: "chevron.backward") { selection = grid.moving(by: -1) }
                Button("Today") { selection = now }
                    .modifier(KeyTarget { selection = now })
                monthButton("Next Month", symbol: "chevron.forward") { selection = grid.moving(by: 1) }
            }
            .controlSize(.small)
        }
        .task(id: query) {
            let result = await app.clock.events(on: day)
            guard !Task.isCancelled else { return }
            loadedDay = day
            events = result
        }
    }

    private func monthButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 14, height: 16) }
            .buttonStyle(.borderless).accessibilityLabel(label).help(label).modifier(KeyTarget(action: action))
    }

    private func month(_ grid: CalendarMonth, current: Date, now: Date) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
            ForEach(Array(grid.weekdays.enumerated()), id: \.offset) { _, name in
                Text(name).font(.subheadline).foregroundStyle(.secondary).frame(height: 18).accessibilityHidden(true)
            }
            ForEach(Array(grid.days.enumerated()), id: \.offset) { _, day in
                if let day {
                    CalendarDay(date: day, isToday: Calendar.current.isDate(day, inSameDayAs: now),
                                selected: Calendar.current.isDate(day, inSameDayAs: current)) { selection = day }
                } else { Color.clear.frame(height: 26).accessibilityHidden(true) }
            }
        }
    }

    @ViewBuilder private func agenda(_ day: DateInterval?) -> some View {
        switch app.clock.access {
        case .fullAccess:
            HStack {
                Text(day?.start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()) ?? "Upcoming")
                    .font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                if day != nil {
                    Button("Upcoming") { selection = nil }.controlSize(.small)
                        .modifier(KeyTarget { selection = nil })
                }
            }
            .frame(height: Metrics.rowHeight).padding(.horizontal, Metrics.rowSide)
            if day != loadedDay {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: Metrics.rowHeight)
            } else if events.isEmpty {
                PopoverNote(day == nil ? "No upcoming events" : "No events on this day")
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(events) { event in
                            PopoverRow(title: event.title, detail: Self.when(event, on: day), action: Self.openCalendar) {
                                RoundedRectangle(cornerRadius: 1.5).fill(event.color).frame(width: 3, height: 16)
                            }
                            .help(event.title)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(events.count, 5)) * Metrics.rowHeight)
                .id(day)
            }
        case .notDetermined:
            PopoverRow("Show My Events…", symbol: "calendar") { Task { await app.clock.askForEvents() } }
                .help("macOS asks for access to your calendars. UniBar only reads them.")
        default:
            PopoverNote("UniBar has no access to your calendars.")
            PopoverButton("Open Calendar Access Settings…") { SettingsPage.calendars.open() }
        }
    }

    private static func openCalendar() {
        PopoverCenter.shared.close()
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private static func when(_ event: CalendarEvent, on interval: DateInterval?) -> String {
        if let interval {
            if event.isAllDay { return "All day" }
            if event.start < interval.start { return "Continues" }
            return event.start.formatted(date: .omitted, time: .shortened)
        }
        let isToday = Calendar.current.isDateInToday(event.start)
        let day = isToday ? "Today" : event.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if event.start < .now { return event.isAllDay ? "Today" : "Now" }
        if event.isAllDay { return day }
        let time = event.start.formatted(date: .omitted, time: .shortened)
        return isToday ? time : day + " " + time
    }
}

private struct CalendarDay: View {
    let date: Date
    let isToday: Bool
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(date.formatted(.dateTime.day())).monospacedDigit().fontWeight(isToday || selected ? .bold : .regular)
                .foregroundStyle(selected ? Color(nsColor: .alternateSelectedControlTextColor) : isToday ? Color.accentColor : Color.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(selected ? Color.accentColor : .clear))
                .overlay { if isToday && !selected { Circle().strokeBorder(Color.accentColor) } }
                .frame(maxWidth: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .modifier(KeyTarget(isHovered: hovered, action: action))
        .onHover { hovered = $0 }
        .accessibilityLabel((isToday ? "Today, " : "") + date.formatted(date: .complete, time: .omitted))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
