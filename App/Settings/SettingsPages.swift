import AppKit
import SwiftUI
import UniBarCore

/// The pages of the settings window. Each thing has its place on exactly one of them.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, bar, apps, icons, windows, shortcuts
    var id: Self { self }
    var title: String {
        switch self {
        case .general: "General"
        case .bar: "Bar"
        case .apps: "Apps"
        case .icons: "Menu Bar Icons"
        case .windows: "Windows"
        case .shortcuts: "Shortcuts"
        }
    }
    var keyboardHint: String {
        guard let index = Self.allCases.firstIndex(of: self) else { return title }
        return "\(title) (⌘\(index + 1))"
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .bar: "dock.rectangle"
        case .apps: "square.grid.2x2"
        case .icons: "menubar.arrow.up.rectangle"
        case .windows: "macwindow.on.rectangle"
        case .shortcuts: "keyboard"
        }
    }
}

/// Search the words people use for a setting as well as its visible label.
enum SettingsTopic: CaseIterable {
    case login, dock, permissions, about, appearance, hiding, layout, parts, apps, hover, launcher
    case icons, controls, activities, pictures, clearance, snapping, previews, desktops, keys, snapKeys, emergency

    var tab: SettingsTab {
        switch self {
        case .login, .hiding, .dock, .permissions, .about: .general
        case .appearance, .layout, .parts: .bar
        case .apps, .hover, .launcher: .apps
        case .icons, .controls, .activities, .pictures: .icons
        case .clearance, .snapping, .previews, .desktops: .windows
        case .keys, .snapKeys, .emergency: .shortcuts
        }
    }

    private var keywords: String {
        switch self {
        case .login: "open at login startup launch automatically"
        case .dock:
            "Dock and macOS menu bar, leave as they are, hide automatically, keep hidden, "
                + "also in full screen, if something did not come back, restore, rescue"
        case .permissions:
            "Permissions, access to this Mac, privacy, system app protection override, accessibility, rescue, screen recording, location, wifi, "
                + "bluetooth, calendars, automation, files folders, focus"
        case .about: "About, version, welcome guide, remove UniBar, uninstall"
        case .appearance:
            "Appearance, style, like macOS, deep, flat, size, small medium large, shape, floating, edge to edge, light or dark, auto, fine tuning, "
                + "material, frosted glass, clear glass, no glass, background, see through, solid, transparency, opacity, depth, tint with the accent "
                + "color, corners, square roundness, space at the sides, space below, margin, glass of all apps, open appearance settings, restore "
                + "defaults"
        case .hiding:
            "Hide the bar automatically, autohide, auto hide, hover, bottom edge, show, appear after, disappear after, delay, slide time, "
                + "speed, animation, seconds, restore defaults"
        case .layout: "Show, layout, compact, everything, custom, presets, bar setup, Expanded, Standard"
        case .parts:
            "Parts of the bar, order, hide, launcher, app menus, desktops, apps, menu bar icons and controls, clock, when space is short, priority, "
                + "restore defaults"
        case .apps:
            "Open apps, one button for each window, one icon for each app, windows or apps when space is short, grouping, name on the button, app "
                + "name, window title, none, pinned apps that are closed, recent apps, in the bar, behind the More Apps button, hidden, folders, add, "
                + "trash, hover over the arrow, show more apps, collapse after launch"
        case .hover:
            "Under the pointer, above the bar, hover, window previews, previews open after, delay, speed, name, nothing, closed apps, magnify, lift,"
                + " highlight, strength, smoothness, fine tuning, restore defaults, show pop-ups on hover for running apps, popup, disable"
        case .launcher:
            "Launcher, start with recent work, new downloads and screenshots, closed windows, history, hidden files, apps that are not remembered, "
                + "recent work and apps, clear, open settings, show"
        case .icons: "Order, more icons, icons in the bar, hide, count, visible"
        case .controls:
            "Controls, sound, volume, wifi, network, bluetooth, keyboard, "
                + "in one button, one button each, processor, CPU load"
        case .activities: "Live activities, now playing, music, app control, timers and others"
        case .pictures: "Pictures, icons look as in the macOS menu bar, appearance, screen recording, fine tuning"
        case .clearance:
            "Keep windows above the bar, clear, apps that may cover it, "
                + "exceptions, exclude, add app, remove"
        case .snapping: "Snap windows, drag, tile, snapping"
        case .previews: "Pictures in the window switcher and window lists, previews, screen recording"
        case .desktops: "Reverse scrolling between desktops, spaces, open keyboard settings"
        case .keys:
            "Keyboard, hotkeys, launcher, switch windows, move the keyboard to the bar, "
                + "go to what needs you"
        case .snapKeys:
            "Keyboard, hotkeys, snap windows, snapping is off, turn on, "
                + "left half, right half, fill, center, return to previous size, undo"
        case .emergency: "Keyboard, hotkeys, emergency, quit UniBar and restore the Dock, rescue"
        }
    }

    static func matches(_ query: String) -> Set<Self>? {
        let normalized = query.replacingOccurrences(of: "wi-fi", with: "wifi", options: .caseInsensitive)
        let terms = normalized.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !terms.isEmpty else { return nil }
        return Set(allCases.filter { topic in
            let words = topic.tab.title + " " + topic.keywords
            return terms.allSatisfy { words.localizedStandardContains(String($0)) }
        })
    }
}

extension EnvironmentValues {
    @Entry var matchingTopics: Set<SettingsTopic>?
}

private struct TopicFilter: ViewModifier {
    let topic: SettingsTopic
    @Environment(\.matchingTopics) private var matches

    @ViewBuilder func body(content: Content) -> some View {
        if matches?.contains(topic) != false { content }
    }
}

extension View {
    func settingsTopic(_ topic: SettingsTopic) -> some View { modifier(TopicFilter(topic: topic)) }
}

struct SettingsView: View {
    let app: AppState
    @Bindable var navigation: SettingsNavigation
    @State private var state = SystemState()
    @FocusState private var searchFocused: Bool

    var body: some View {
        let matches = SettingsTopic.matches(navigation.query)
        let tabs = SettingsTab.allCases.filter { tab in matches?.contains { $0.tab == tab } ?? true }
        let selected = tabs.contains(navigation.tab) ? navigation.tab : tabs.first
        NavigationSplitView {
            List(tabs, selection: Binding<SettingsTab?>(
                get: { selected }, set: { if let tab = $0 { navigation.tab = tab } }
            )) { tab in
                Label(tab.title, systemImage: tab.symbol)
                    .help(tab.keyboardHint)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 250)
            .toolbar(removing: .sidebarToggle)
            .searchable(text: $navigation.query, placement: .sidebar, prompt: "Search Settings")
            .searchFocused($searchFocused)
            .onChange(of: navigation.findRequest) { searchFocused = true }
            .onSubmit(of: .search) {
                if let selected { navigation.tab = selected }
                searchFocused = false
            }
        } detail: {
            if let selected {
                Form {
                    if let warning = app.settings.warning { Label(warning, systemImage: "exclamationmark.triangle") }
                    page(selected)
                }
                    .formStyle(.grouped)
                    .environment(\.matchingTopics, matches)
                    .id(selected)
                    .navigationTitle(selected.title)
                    .toolbar {
                        if matches != nil {
                            Button("Show All") { navigation.open(selected) }
                                .help("Clear the search and show all settings on this page")
                        }
                    }
            } else {
                ContentUnavailableView.search(text: navigation.query)
            }
        }
        .task(id: app.isRunning) { if app.isRunning { await state.follow(app) } }
    }

    @ViewBuilder private func page(_ tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralPage(app: app, settings: app.settings, state: state)
        case .bar: BarPage(settings: app.settings)
        case .apps: AppsPage(app: app, settings: app.settings, state: state)
        case .icons: IconsPage(app: app, settings: app.settings, state: state)
        case .windows: WindowsPage(app: app, settings: app.settings, state: state)
        case .shortcuts: ShortcutsPage(settings: app.settings)
        }
    }
}

// MARK: General

private struct GeneralPage: View {
    let app: AppState
    @Bindable var settings: SettingsStore
    let state: SystemState
    @State private var problem: String?

    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        if !state.conflicts.isEmpty { Section { ConflictNote(state: state) } }
        HidingSection(settings: settings).settingsTopic(.hiding)
        Section {
            Toggle("Open at login", isOn: Binding(get: { state.opensAtLogin }, set: { isOn in
                problem = LoginItem.set(isOn)
                Task { await state.refresh() }
            }))
            .onChange(of: state.opensAtLogin) { _, enabled in if enabled { problem = nil } }
            if let problem { Text(problem).font(.callout) }
        }
        .settingsTopic(.login)
        Section {
            Picker("Dock and macOS menu bar", selection: HideChoice.binding(app)) {
                ForEach(HideChoice.all, id: \.self) { Text(HideChoice.title($0)).tag($0).selectionDisabled($0 != .native && !state.rescueReady) }
            }
            if app.bars.machine.mode == .enhanced { Toggle("Also in full screen", isOn: $settings.value.guardInFullScreen) }
            MenuBarHint(mode: app.bars.machine.mode, state: state)
            if let message = app.bars.message { Text(message).font(.callout) }
            LabeledContent("If something did not come back") { Button("Restore") { OldBars.choose(.native, app: app); app.bars.restoreNow() } }
        } footer: { Text(HideChoice.detail(app.bars.machine.mode)) }
        .settingsTopic(.dock)
        Permissions(app: app, state: state).settingsTopic(.permissions)
        Section {
            LabeledContent("UniBar \(version)") {
                Button("Welcome Guide") { SettingsWindow.shared.showWelcome(app: app) }
                Button("Remove UniBar…", role: .destructive) { Remover.ask(app) }
            }
        }
        .settingsTopic(.about)
    }
}

/// What macOS has to allow. One line as long as everything works.
private struct Permissions: View {
    let app: AppState
    let state: SystemState
    @State private var isOpen = false
    @Environment(\.matchingTopics) private var matches

    var body: some View {
        Section("Permissions") {
            if !app.permitted { AccessSteps(app: app) }
            if !state.rescueReady { RescueStatus(state: state) }
            DisclosureGroup(isExpanded: $isOpen) {
                if app.permitted { row("System & App Protection Override", "Menus, icons, and windows", true) { Permission.ask() } }
                row("Screen Recording", "Window previews, Now Playing, and some app panels", state.screenRecording) { NeedsRecording.ask() }
                row("Location", "Wi-Fi network names", state.location) { SettingsPage.location.open() }
                row("Bluetooth", "Your devices", state.bluetooth) { SettingsPage.bluetoothAccess.open() }
                row("Calendars", "Your next events", state.calendars) { SettingsPage.calendars.open() }
                row("Automation", "Empty Trash, Dark Mode, and Open at Login", nil) { SettingsPage.automation.open() }
                row("Files & Folders", "Folders in the bar, new downloads and screenshots", nil) { SettingsPage.files.open() }
                row("Focus", "Whether a Focus is on", nil) { SettingsPage.focusAccess.open() }
                Text("macOS shows a purple dot while UniBar makes a picture of a window.").font(.callout).foregroundStyle(.secondary)
            } label: {
                LabeledContent("Access to this Mac") { Text(summary) }
            }
        }
        .onChange(of: matches != nil, initial: true) { _, searching in if searching { isOpen = true } }
    }

    private var summary: String {
        let off = [state.screenRecording, state.location, state.bluetooth, state.calendars].filter { !$0 }.count
        if !app.permitted { return "Access required" }
        return off == 0 ? "4 optional permissions on" : "\(off) of 4 optional permissions off"
    }

    /// `isOn` is nil when macOS does not tell without asking the user.
    private func row(_ name: String, _ reason: String, _ isOn: Bool?, open: @escaping () -> Void) -> some View {
        LabeledContent {
            if let isOn { Image(systemName: isOn ? "checkmark.circle.fill" : "circle").accessibilityLabel(isOn ? "On" : "Off") }
            Button("Open…", action: open).accessibilityLabel("Open the settings of \(name)")
        } label: {
            Text(name)
            Text(reason)
        }
    }
}

// MARK: Apps

private struct AppsPage: View {
    let app: AppState
    @Bindable var settings: SettingsStore
    let state: SystemState

    var body: some View {
        Section {
            Picker("Open apps", selection: $settings.value.windowButtons) {
                Text("One button for each window").tag(Grouping.off)
                Text("One icon for each app").tag(Grouping.on)
                Text("Windows, or apps when space is short").tag(Grouping.whenShort)
            }
            if settings.value.windowButtons != .on {
                Picker("Name on the button", selection: $settings.value.titles) {
                    Text("App name").tag(TitleStyle.app)
                    Text("Window title").tag(TitleStyle.window)
                    Text("None").tag(TitleStyle.none)
                }
            }
            place("Pinned apps that are closed", $settings.value.closedApps)
            place("Recent apps", $settings.value.recentApps)
            if settings.value.closedApps == .fold || settings.value.recentApps == .fold {
                Toggle("Show more apps on hover", isOn: $settings.value.autoExpandApps)
                Text("Hover over More Apps to expand the row. It folds back when you launch an app.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            LabeledContent("Folders") {
                if settings.value.showFolders { Button("Add…") { addFolder() } }
                Toggle("Folders", isOn: $settings.value.showFolders).labelsHidden().toggleStyle(.switch)
            }
            Toggle("Trash", isOn: $settings.value.showTrash)
        }
        .settingsTopic(.apps)
        Section("Under the pointer") {
            Toggle("Show pop-ups on hover for running apps", isOn: $settings.value.runningAppPopups)
            Picker("Above the bar", selection: $settings.value.hoverShows) {
                Text("Window previews").tag(HoverShows.previews)
                Text("Name").tag(HoverShows.name)
                Text("Nothing").tag(HoverShows.nothing)
            }
            if settings.value.hoverShows == .previews { NeedsRecording(state: state) }
            Picker("Closed apps", selection: $settings.value.hoverEffect) {
                Text("Magnify").tag(HoverEffect.magnify)
                Text("Lift").tag(HoverEffect.lift)
                Text("Highlight").tag(HoverEffect.highlight)
                Text("Nothing").tag(HoverEffect.none)
            }
            FineTuning { hover }
        }
        .settingsTopic(.hover)
        LauncherSettings(app: app, settings: settings).settingsTopic(.launcher)
    }

    @ViewBuilder private var hover: some View {
        let effect = settings.value.hoverEffect
        if effect == .magnify || effect == .lift { SettingsSlider("Strength", $settings.value.hoverStrength, "Slight", "Strong") }
        if effect == .magnify {
            // Next to names nothing can grow, and then nothing moves either.
            if !settings.value.showsNames { SettingsSlider("Smoothness", $settings.value.hoverSmoothness, "Direct", "Soft") } else {
                Text("Beside names, icons lift instead of growing.").font(.callout).foregroundStyle(.secondary)
            }
        }
        if settings.value.hoverShows == .previews {
            SecondsSlider("Previews open after", $settings.value.hoverDelay, 0.1...1.5)
        }
        RestoreDefaults(settings: settings) { value in
            let standard = UniBarSettings()
            value.hoverEffect = standard.hoverEffect
            value.hoverStrength = standard.hoverStrength
            value.hoverSmoothness = standard.hoverSmoothness
            value.runningAppPopups = standard.runningAppPopups
            value.hoverShows = standard.hoverShows
            value.hoverDelay = standard.hoverDelay
        }
    }

    private func place(_ title: String, _ choice: Binding<BarPlace>) -> some View {
        Picker(title, selection: choice) {
            Text("In the bar").tag(BarPlace.show)
            Text("Behind the More Apps button").tag(BarPlace.fold)
            Text("Hidden").tag(BarPlace.hide)
        }
    }

    private func addFolder() {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.allowsMultipleSelection) = (true, false, true)
        panel.prompt = "Add"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            for url in panel.urls { app.apps.addFolder(url) }
        }
    }
}

/// What the launcher remembers, and how to make it forget.
private struct LauncherSettings: View {
    let app: AppState
    @Bindable var settings: SettingsStore
    @State private var asks = false

    var body: some View {
        Section {
            Toggle("Start with recent work", isOn: $settings.value.showContinue)
            Toggle("New downloads and screenshots", isOn: Binding(get: { settings.value.showArrivals && settings.value.arrivalsAllowed }, set: { isOn in
                settings.value.showArrivals = isOn
                if isOn { settings.value.arrivalsAllowed = true }
            })).disabled(!settings.value.showContinue)
            Toggle("Closed windows", isOn: $settings.value.remembersWindows).disabled(!settings.value.showContinue)
                .onChange(of: settings.value.remembersWindows) { _, isOn in if !isOn { app.work.forgetWindows() } }
            if let closed = ContinueText.closed(app.arrivals.closed) {
                LabeledContent(closed) { Button("Open Settings…") { SettingsPage.files.open() } }
            }
            if !settings.value.continueHidden.isEmpty {
                DisclosureGroup("Hidden files") {
                    ForEach(settings.value.continueHidden, id: \.self) { path in
                        LabeledContent(URL(filePath: path).lastPathComponent) { Button("Show") { settings.value.continueHidden.removeAll { $0 == path } } }.help(path)
                    }
                }
            }
            if !settings.value.continueSkips.isEmpty {
                DisclosureGroup("Apps that are not remembered") {
                    ForEach(settings.value.continueSkips, id: \.self) { id in
                        LabeledContent(WindowsPage.name(id)) { Button("Remember") { settings.value.continueSkips.removeAll { $0 == id } } }
                    }
                }
            }
            LabeledContent("Recent work and apps") {
                Button("Clear…") { asks = true }
                    .confirmationDialog("Clear recent work?", isPresented: $asks) {
                        Button("Clear", role: .destructive) { app.work.forgetEverything() }
                    } message: { Text("Also pins, hidden files, closed windows, and recent apps. No file is deleted.") }
            }
        } header: { Text("Launcher") } footer: { Text("Remembers files and closed windows on this Mac only. Titles are kept for three days.") }
    }
}

// MARK: Menu bar icons

private struct IconsPage: View {
    let app: AppState
    @Bindable var settings: SettingsStore
    let state: SystemState
    /// The line in the list between the icons in the bar and the ones under More Icons.
    private static let line = "\u{0}line"

    var body: some View {
        let total = app.tray.visible.count, count = min(settings.value.trayCount, total)
        Section {
            if app.tray.icons.isEmpty {
                Text(app.permitted ? "No icons found yet." : "UniBar needs its permission to find the icons.").foregroundStyle(.secondary)
            } else {
                if total > 0 {
                    LabeledContent("Icons in the bar") {
                        HStack {
                            Slider(value: Binding(get: { Double(count) }, set: { settings.value.trayCount = Int($0) >= total ? UniBarSettings.allIcons : Int($0) }),
                                   in: 0...Double(total), step: 1).labelsHidden().accessibilityLabel("Icons in the bar")
                                .accessibilityValue("\(count) of \(total)")
                            Text(count >= total ? "All" : "\(count)").monospacedDigit().frame(width: 30, alignment: .trailing).accessibilityHidden(true)
                        }
                    }
                }
                OrderList(items: items(count), save: save) { row($0) }
            }
        } footer: { Text("Drag an icon below the line to keep it under More Icons.") }
        .settingsTopic(.icons)
        Section("Controls") {
            Picker("Sound, Wi-Fi, Bluetooth, keyboard", selection: $settings.value.singleControls) {
                Text("In one button").tag(false)
                Text("One button each").tag(true)
            }
            Toggle("Processor", isOn: $settings.value.showLoad)
        }
        .settingsTopic(.controls)
        Section {
            Toggle("Now Playing", isOn: $settings.value.showNowPlaying)
            Toggle("App Control", isOn: $settings.value.showAppControl)
            Toggle("Timers and others", isOn: $settings.value.showOtherPills)
            if settings.value.showNowPlaying || settings.value.showAppControl || settings.value.showOtherPills { NeedsRecording(state: state) }
        } header: { Text("Live Activities") } footer: { Text("These always stay in the macOS menu bar, too.") }
        .settingsTopic(.activities)
        Section {
            FineTuning {
                Toggle("Icons look as in the macOS menu bar", isOn: $settings.value.trayPictures)
                if settings.value.trayPictures { NeedsRecording(state: state) }
            }
        }
        .settingsTopic(.pictures)
    }

    private func items(_ count: Int) -> [String] {
        let ids = app.tray.visible.map(\.id)
        return ids.prefix(count) + [Self.line] + ids.dropFirst(count) + app.tray.hidden.map(\.id)
    }

    /// Icons above the line stand in the bar. With "All", an icon below it is hidden for itself, so later icons still come into the bar.
    private func save(_ new: [String]) {
        guard let place = new.firstIndex(of: Self.line) else { return }
        let above = Array(new[..<place]), below = Array(new[(place + 1)...]), wasAll = settings.value.trayCount >= app.tray.visible.count
        withAnimation(.bar) {
            settings.value.trayHidden.removeAll { above.contains($0) }
            if wasAll { settings.value.trayHidden += below.filter { !settings.value.trayHidden.contains($0) } }
            let hidden = settings.value.trayHidden
            settings.value.trayCount = below.allSatisfy(hidden.contains) ? UniBarSettings.allIcons : above.count
            app.tray.saveOrder(above + below)
        }
    }

    @ViewBuilder private func row(_ id: String) -> some View {
        if id == Self.line {
            Text("More Icons").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        } else if let icon = app.tray.icons.first(where: { $0.id == id }) {
            HStack {
                Group {
                    if let picture = app.tray.icon(icon) { IconView(picture, size: 18) } else { Image(systemName: icon.symbol ?? "app.dashed") }
                }
                .frame(width: 18, height: 18)
                Text(app.tray.name(icon)).lineLimit(1)
                Text(icon.text).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

// MARK: Windows

private struct WindowsPage: View {
    struct Choice: Identifiable { let id: String; let name: String }
    let app: AppState
    @Bindable var settings: SettingsStore
    let state: SystemState

    var body: some View {
        Section {
            Toggle("Keep windows above the bar", isOn: $settings.value.keepClear).disabled(settings.value.autoHide)
            if settings.value.autoHide {
                Text("Windows can use the whole screen while the bar hides itself.").font(.callout).foregroundStyle(.secondary)
            } else if settings.value.keepClear {
                DisclosureGroup("Apps that may cover it") {
                    ForEach(settings.value.keepClearSkips, id: \.self) { id in
                        LabeledContent(Self.name(id)) { Button("Remove") { settings.value.keepClearSkips.removeAll { $0 == id } } }
                    }
                    let choices = others
                    Menu("Add App") {
                        ForEach(choices) { choice in Button(choice.name) { settings.value.keepClearSkips.append(choice.id) } }
                    }
                    .fixedSize()
                    .disabled(choices.isEmpty)
                }
            }
        }
        .settingsTopic(.clearance)
        Section {
            Toggle("Snap windows", isOn: $settings.value.snapping)
            if let problem = app.snapper.problem { Text(problem).font(.callout) }
        } footer: { Text("Drag a window onto the bar, or use the shortcuts.") }
        .settingsTopic(.snapping)
        Section {
            Toggle("Pictures in the window switcher and window lists", isOn: $settings.value.previews)
            if settings.value.previews { NeedsRecording(state: state) }
        }
        .settingsTopic(.previews)
        Section {
            Toggle("Reverse scrolling between desktops", isOn: $settings.value.reverseScroll)
            if let problem = app.desktops.problem {
                Text(problem).font(.callout)
                Button("Open Keyboard Settings…") { SettingsPage.keyboard.open() }
            }
        } footer: { Text("macOS does not let apps move a window to another desktop.") }
        .settingsTopic(.desktops)
    }

    /// The apps that are open now and are not on the list yet.
    private var others: [Choice] {
        var excluded = Set(settings.value.keepClearSkips)
        return app.apps.running.compactMap { running -> Choice? in
            guard running.activationPolicy == .regular, let id = running.bundleIdentifier, excluded.insert(id).inserted else { return nil }
            return Choice(id: id, name: running.localizedName ?? id)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    static func name(_ id: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map(AppStore.name) ?? id
    }
}

// MARK: Shortcuts

private struct ShortcutsPage: View {
    let settings: SettingsStore

    var body: some View {
        let center = ShortcutCenter.shared
        Section {
            ForEach(center.definitions.filter { !$0.isSnapping }) { row($0) }
        } footer: { Text("Click a shortcut to change it.") }
        .settingsTopic(.keys)
        Section {
            if settings.value.snapping { ForEach(center.definitions.filter(\.isSnapping)) { row($0) } } else {
                LabeledContent("Snapping is off") { Button("Turn On") { settings.value.snapping = true } }
            }
        } header: { Text("Snap windows") } footer: {
            if center.voiceOverRuns { Text("Off while VoiceOver is on.") } else if settings.value.snapping { Text("Press left or right again for a third.") }
        }
        .settingsTopic(.snapKeys)
        Section {
            ShortcutRow(id: ShortcutCenter.emergencyID, title: "Quit UniBar and restore the Dock", standard: ShortcutCenter.emergencyStandard, settings: settings)
        } header: { Text("Emergency") } footer: { Text("The rescue helper handles this shortcut independently of UniBar.") }
        .settingsTopic(.emergency)
    }

    private func row(_ definition: ShortcutCenter.Definition) -> some View {
        ShortcutRow(id: definition.id, title: definition.title, standard: definition.standard, settings: settings)
    }
}
