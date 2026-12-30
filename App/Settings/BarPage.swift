import SwiftUI
import UniBarCore

/// How the bar looks, and what it is made of. Every change shows in the real bar at once.
struct BarPage: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Section("Bar setup") {
            SetupPicker(settings: settings)
        }
        .settingsTopic(.layout)
        Section {
            HStack(spacing: 10) { ForEach(ReadyStyle.allCases, id: \.self) { ready($0) } }.padding(.vertical, 4)
            Picker("Size", selection: $settings.value.size) {
                Text("Small").tag(BarSize.small)
                Text("Medium").tag(BarSize.medium)
                Text("Large").tag(BarSize.large)
            }
            .pickerStyle(.segmented)
            Picker("Shape", selection: $settings.value.edgeToEdge) {
                Text("Edge to edge").tag(true)
                Text("Floating").tag(false)
            }
            .pickerStyle(.segmented)
            Picker("Light or dark", selection: $settings.value.look) {
                Text("Auto").tag(BarLook.automatic)
                Text("Light").tag(BarLook.light)
                Text("Dark").tag(BarLook.dark)
            }
            .pickerStyle(.segmented)
            FineTuning { fineTuning }
        }
        .settingsTopic(.appearance)
        Section {
            Picker("Show", selection: Binding(get: { QuickChoice.current(settings.value) }, set: { choice in
                withAnimation(.bar) { choice?.apply(to: &settings.value) }
            })) {
                ForEach(QuickChoice.allCases, id: \.self) { Text($0.title).tag(QuickChoice?.some($0)) }
                if QuickChoice.current(settings.value) == nil {
                    Text("Custom").tag(QuickChoice?.none).selectionDisabled()
                }
            }
            .pickerStyle(.segmented)
        } footer: { Text("Compact has one icon for each app. Everything has all icons and controls.") }
        .settingsTopic(.layout)
        parts.settingsTopic(.parts)
    }

    @ViewBuilder private var fineTuning: some View {
        Picker("Material", selection: $settings.value.material) {
            Text("Frosted glass").tag(BarGlass.frosted)
            Text("Clear glass").tag(BarGlass.clear)
            Text("No glass").tag(BarGlass.plain)
        }
        SettingsSlider("Background", $settings.value.background, "See-through", "Solid")
        SettingsSlider("Depth", $settings.value.depth, "Flat", "Deep")
        Toggle("Tint with the accent color", isOn: Binding(get: { settings.value.tint == .accent }, set: { settings.value.tint = $0 ? .accent : .none }))
        if !settings.value.edgeToEdge {
            SettingsSlider("Corners", $settings.value.roundness, "Square", "Round")
            SettingsSlider("Space at the sides", $settings.value.sideMargin, "None", "Wide", upTo: 60)
            SettingsSlider("Space below", $settings.value.bottomMargin, "None", "Wide", upTo: 24)
        }
        if settings.value.material != .plain {
            LabeledContent("Glass of all apps") { Button("Open Appearance Settings…") { SettingsPage.appearance.open() } }
        }
        RestoreDefaults(settings: settings, reset: Self.reset)
    }

    /// Launcher, menus, desktops, apps, icons and clock: which ones show, in which order, and which ones keep their space.
    @ViewBuilder private var parts: some View {
        Section("Parts of the bar") {
            OrderList(items: order, save: { settings.value.sectionOrder = $0 }) { id in
                Toggle(Self.title(id), isOn: Binding(get: { !settings.value.hiddenSections.contains(id) }, set: { isOn in
                    settings.value.hiddenSections.removeAll { $0 == id }
                    if !isOn { settings.value.hiddenSections.append(id) }
                })).toggleStyle(.checkbox)
            }
            DisclosureGroup("When space is short") {
                OrderList(items: longest, save: { settings.value.compactOrder = $0.reversed() }) { Text(Self.title($0)) }
                Text("The ones at the top keep their space longest.").font(.callout).foregroundStyle(.secondary)
            }
            RestoreDefaults(settings: settings) { value in
                (value.sectionOrder, value.compactOrder, value.hiddenSections) = (SectionID.allCases, [], [])
            }
        }
    }

    /// The launcher never shrinks, so it is not in the second list. This is UniBar's own order, the first to shrink first.
    private static let standard: [SectionID] = [.windows, .tray, .workspaces, .clock, .menus]
    private var order: [SectionID] {
        (settings.value.sectionOrder + SectionID.allCases.filter { !settings.value.sectionOrder.contains($0) }).filter { $0 != .media }
    }
    private var longest: [SectionID] {
        let custom = settings.value.compactOrder.filter { Self.standard.contains($0) }
        return custom.isEmpty ? Self.standard.reversed() : (custom + Self.standard.filter { !custom.contains($0) }).reversed()
    }
    private static func title(_ id: SectionID) -> String {
        switch id {
        case .launcher: "Launcher"
        case .menus: "App menus"
        case .workspaces: "Desktops"
        case .windows: "Apps"
        case .media: "Now Playing"
        case .tray: "Menu bar icons and controls"
        case .clock: "Clock"
        }
    }

    /// A small drawing of the style, and its name.
    private func ready(_ style: ReadyStyle) -> some View {
        var sample = UniBarSettings()
        style.apply(to: &sample)
        let isChosen = style.matches(settings.value)
        return Button { withAnimation(.bar) { style.apply(to: &settings.value) } } label: {
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.42, green: 0.50, blue: 0.60), Color(red: 0.72, green: 0.77, blue: 0.82)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay(alignment: .bottom) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4).fill(.white.opacity(sample.material == .frosted ? 0.4 : sample.material == .clear ? 0.12 : 0))
                            BarBackdrop(settings: sample, corner: 4)
                        }
                        .frame(height: 14).padding(5)
                    }
                    .frame(height: 44)
                    .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isChosen ? Color.accentColor : .clear, lineWidth: 2.5) }
                Text(Self.name(style)).font(.subheadline).fontWeight(isChosen ? .semibold : .regular).lineLimit(1)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private static func name(_ style: ReadyStyle) -> String {
        switch style {
        case .native: "Like macOS"
        case .clear: "Clear"
        case .deep: "Deep"
        case .flat: "Flat"
        case .solid: "Solid"
        }
    }

    private static func reset(_ value: inout UniBarSettings) {
        let standard = UniBarSettings()
        ReadyStyle.native.apply(to: &value)
        value.tint = standard.tint
        value.roundness = standard.roundness
        value.size = standard.size
        value.edgeToEdge = standard.edgeToEdge
        value.sideMargin = standard.sideMargin
        value.bottomMargin = standard.bottomMargin
        value.look = standard.look
    }
}

/// The guide and Settings share a preview. Browsing never changes the live bar.
struct SetupPicker: View {
    let settings: SettingsStore
    @State private var choice = BarSetup.standard

    private var detail: String {
        switch choice {
        case .standard: "Medium glass bar with app names. Keeps your auto-hide setting."
        case .compact: "Small glass bar with one icon per app. Keeps your auto-hide setting."
        case .expanded: "Large bar with window titles. Follows macOS appearance. Reveal it at the bottom edge."
        }
    }

    var body: some View {
        var sample = settings.value
        choice.apply(to: &sample)
        let active = choice.matches(settings.value)
        return VStack(alignment: .leading, spacing: 10) {
            Picker("Preview", selection: $choice) {
                ForEach(BarSetup.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            preview(sample)
            Text(detail).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Changes appearance, layout and hover. Keeps your pins and Dock settings.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(active ? "Applied" : "Apply \(choice.rawValue)") { choice.apply(to: &settings.value) }
                    .disabled(active)
            }
        }
        .onAppear {
            var layout = settings.value
            layout.look = .automatic
            choice = BarSetup.allCases.first { $0.matches(layout) } ?? .standard
        }
    }

    private func preview(_ sample: UniBarSettings) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "square.grid.2x2.fill")
            Text("File").fontWeight(.medium)
            Spacer()
            Image(systemName: "folder.fill")
            if sample.showsNames { Text(sample.titles == .window ? "Documents" : "Finder") }
            Image(systemName: "safari.fill")
            Spacer()
            Image(systemName: "wifi")
            Image(systemName: "speaker.wave.2.fill")
            Text("9:41").monospacedDigit()
        }
        .font(.callout).padding(.horizontal, 12)
        .frame(height: BarStyle.height(sample.size))
        .background { BarBackdrop(settings: sample, corner: 0) }
        .frame(height: 56, alignment: .bottom)
        .background(LinearGradient(colors: [.secondary.opacity(0.2), .blue.opacity(0.24)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: Metrics.rowCorner, style: .continuous))
        .accessibilityHidden(true)
    }
}
