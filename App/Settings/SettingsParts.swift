import AppKit
import SwiftUI
import UniBarCore

/// What most people never need. It stays closed until somebody looks for it.
struct FineTuning<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.matchingTopics) private var matches
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Fine-tuning", isExpanded: $expanded) { content }
            .onChange(of: matches != nil, initial: true) { _, searching in if searching { expanded = true } }
    }
}

/// The one button that goes back, wherever something can be changed a lot.
struct RestoreDefaults: View {
    let settings: SettingsStore
    let reset: (inout UniBarSettings) -> Void

    var body: some View {
        HStack {
            Spacer()
            Button("Restore Defaults") {
                withAnimation(.bar) { reset(&settings.value) }
            }
            .disabled(isDefault)
        }
    }

    private var isDefault: Bool {
        var copy = settings.value
        reset(&copy)
        return copy == settings.value
    }
}

/// A slider with a word at each end.
struct SettingsSlider: View {
    let title: String
    let value: Binding<Double>
    let low: String
    let high: String
    let limit: Double

    init(_ title: String, _ value: Binding<Double>, _ low: String, _ high: String, upTo limit: Double = 1) {
        (self.title, self.value, self.low, self.high, self.limit) = (title, value, low, high, limit)
    }
    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(low).font(.subheadline).foregroundStyle(.secondary).frame(width: 72, alignment: .trailing)
                Slider(value: value, in: 0...limit).labelsHidden().accessibilityLabel(title)
                    .accessibilityValue(limit == 1
                        ? Text(value.wrappedValue, format: .percent.precision(.fractionLength(0)))
                        : Text("\(value.wrappedValue, format: .number.precision(.fractionLength(1))) points"))
                Text(high).font(.subheadline).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            }
        }
    }
}

/// Shown only where a choice that needs it is on, and only as long as macOS has not allowed it.
struct NeedsRecording: View {
    let state: SystemState
    var body: some View {
        if !state.screenRecording {
            LabeledContent("Needs Screen Recording") {
                Button("Allow…") { Self.ask() }.accessibilityLabel("Allow Screen Recording")
            }
        }
    }
    static func ask() { CGRequestScreenCaptureAccess(); SettingsPage.screenRecording.open() }
}

/// A list the user puts in order by dragging. VoiceOver gets "Move up" and "Move down" instead.
struct OrderList<Item: Hashable, Row: View>: View {
    let items: [Item]
    let save: ([Item]) -> Void
    @ViewBuilder let row: (Item) -> Row
    private static var rowHeight: CGFloat { 28 }

    var body: some View {
        List {
            ForEach(items, id: \.self) { item in
                HStack {
                    row(item)
                    Spacer(minLength: 8)
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(height: Self.rowHeight - 8)
                .accessibilityActions {
                    if item != items.first { Button("Move up") { shift(item, by: -1) } }
                    if item != items.last { Button("Move down") { shift(item, by: 1) } }
                }
            }
            .onMove { from, to in
                var changed = items
                changed.move(fromOffsets: from, toOffset: to)
                save(changed)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .frame(height: min(CGFloat(items.count) * Self.rowHeight + 10, 340))
    }

    private func shift(_ item: Item, by step: Int) {
        guard let from = items.firstIndex(of: item), items.indices.contains(from + step) else { return }
        var changed = items
        changed.swapAt(from, from + step)
        save(changed)
    }
}
