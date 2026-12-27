import SwiftUI

/// What people change most, and the way to everything else. What macOS keeps for itself opens Apple's own control.
/// Every page opens in the same popover, with a way back.
struct ControlsPage: View {
    enum Page { case main, wifi, bluetooth, focus, sound, more, load }
    let app: AppState
    let popover: String
    @State private var page = Page.main

    var body: some View {
        switch page {
        case .main: main
        case .wifi: WiFiPage(wifi: app.wifi, back: home)
        case .bluetooth: BluetoothPage(bluetooth: app.bluetooth, back: home)
        case .focus: FocusPage(focus: app.focus, back: home)
        case .sound: SoundPage(sound: app.sound, back: home)
        case .more: more
        case .load: PopoverPage(title: "This Mac", back: { page = .more }, content: { LoadReadings(load: app.load, popover: popover) })
        }
    }

    private func home() { page = .main }

    private var main: some View {
        PopoverPage(title: "Controls") {
            PopoverRow(title: "Wi-Fi", detail: app.wifi.text, opens: true, isOn: Binding(get: { app.wifi.state.isOn }, set: { app.wifi.setPower($0) }),
                       canSwitch: app.wifi.state.exists) { page = .wifi } lead: { RowSymbol(app.wifi.symbol) }
            if let problem = app.wifi.problem { PopoverNote(problem, isProblem: true) }
            PopoverRow(title: "Bluetooth", detail: app.bluetooth.text, opens: true) { page = .bluetooth } lead: { BluetoothMark() }
            PopoverRow("Focus", symbol: "moon.fill", detail: app.focus.text, opens: true) { page = .focus }
            PopoverRow("Dark Mode", symbol: "circle.lefthalf.filled", isOn: Binding(get: { app.appearance.isDark }, set: { app.appearance.setDark($0) }),
                       canSwitch: !app.appearance.isChanging)
            if let problem = app.appearance.problem {
                PopoverNote(problem, isProblem: true)
                if app.appearance.isDenied { PopoverButton("Open Automation Settings…") { SettingsPage.automation.open() } }
            }
            PopoverLine()
            VolumeSlider(sound: app.sound) { page = .sound }
            if let problem = app.sound.problem { PopoverNote(problem, isProblem: true) }
            BrightnessButtons()
            PopoverLine()
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    NativeTile("Control Center", "switch.2") { NativeControls.controlCenter(app) }
                    NativeTile("AirDrop", "dot.radiowaves.left.and.right") { NativeControls.airDrop(app) }
                }
                GridRow {
                    NativeTile("Mirroring", "rectangle.on.rectangle") { NativeControls.screenMirroring(app) }
                    NativeTile("Notifications", "bell") { NativeControls.notificationCenter(app) }
                }
            }
            .padding(.bottom, 6)
            PopoverRow("More", symbol: "ellipsis.circle", opens: true) { page = .more }
        }
        .onAppear { app.wifi.refresh(); app.bluetooth.refresh(); app.focus.refresh(); app.appearance.read() }
    }

    private var more: some View {
        PopoverPage(title: "More", back: home) {
            macSwitch("Stage Manager", "squares.leading.rectangle", MacSwitch.shared.stageManager, MacSwitch.stage)
            macSwitch("Hide the Dock", "dock.arrow.down.rectangle", MacSwitch.shared.dockHides, MacSwitch.dock)
            PopoverLine()
            PopoverRow("Spotlight", symbol: "magnifyingglass") { NativeControls.spotlight(app) }
            PopoverRow("Siri", symbol: "waveform") { NativeControls.siri(app) }
            PopoverRow("Switch User", symbol: "person.2") { NativeControls.switchUser(app) }
            PopoverRow("Lock Screen", symbol: "lock") { NativeControls.lockScreen(app) }
            PopoverLine()
            PopoverRow("This Mac", symbol: "cpu", detail: app.load.processorText, opens: true) { page = .load }
            PopoverRow("Display Settings…", symbol: "display") { SettingsPage.displays.open() }
            if app.canShowMenuBar { PopoverRow("Show macOS Menu Bar", symbol: "menubar.rectangle") { app.showMenuBar() } }
        }
        .onAppear { MacSwitch.shared.refresh(); app.load.show(in: popover) }
    }

    private func macSwitch(_ title: String, _ symbol: String, _ isOn: Bool, _ name: String) -> some View {
        PopoverRow(title, symbol: symbol, isOn: Binding(get: { isOn }, set: { wanted in
            Task { await MacSwitch.shared.set(name, to: wanted, in: app.tray) }
        }))
    }
}

/// A button that opens one of Apple's own controls.
struct NativeTile: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @State private var isHovered = false

    init(_ title: String, _ symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                RowSymbol(symbol).frame(width: Metrics.rowSymbol)
                Text(title).font(.callout.weight(.medium)).lineLimit(1).minimumScaleFactor(0.9)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Metrics.rowSide).frame(maxWidth: .infinity, minHeight: 40).contentShape(.rect)
        }
        .buttonStyle(.plain).modifier(KeyTarget(isHovered: isHovered, rest: 0.05, action: action)).onHover { isHovered = $0 }
    }
}

/// Mute and volume of the output that is in use. The arrow leads to the outputs.
struct VolumeSlider: View {
    let sound: SoundStore
    var open: (() -> Void)?
    var body: some View {
        HStack(spacing: 8) {
            Button { sound.setMuted(!sound.isMuted) } label: { RowSymbol(sound.symbol).frame(width: Metrics.rowSymbol, height: 20).contentShape(.rect) }
                .buttonStyle(.plain).disabled(!sound.canMute).accessibilityLabel(sound.isMuted ? "Unmute" : "Mute")
                .help(sound.isMuted ? "Unmute" : "Mute")
            if sound.volume != nil {
                Slider(value: Binding(get: { sound.volume ?? 0 }, set: { sound.setVolume($0) }), in: 0...1)
                    .controlSize(.small).accessibilityLabel("Output volume").accessibilityValue(sound.text)
                Text(sound.text).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing).accessibilityHidden(true)
            } else {
                Text(sound.text).font(.callout).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let open {
                Button(action: open) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary).frame(width: 20, height: 20)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityLabel("Outputs and inputs").help("Choose speakers and microphones")
            }
        }
        .padding(.leading, Metrics.rowSide).padding(.trailing, open == nil ? Metrics.rowSide : 2).frame(height: Metrics.rowHeight)
        .modifier(KeyTarget(isEnabled: open != nil || sound.volume != nil || sound.canMute, adjust: { sound.step(up: $0) }, action: {
            if let open { open() } else if sound.canMute { sound.setMuted(!sound.isMuted) }
        }))
    }
}

/// Brightness through the keyboard's own keys.
struct BrightnessButtons: View {
    var body: some View {
        HStack(spacing: 8) {
            RowSymbol("sun.max.fill").frame(width: Metrics.rowSymbol)
            Text("Brightness")
            Spacer()
            HStack(spacing: 6) {
                Button { KeyPoster.media(3) } label: { Image(systemName: "sun.min") }.accessibilityLabel("Darker")
                Button { KeyPoster.media(2) } label: { Image(systemName: "sun.max") }.accessibilityLabel("Brighter")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight)
        .modifier(KeyTarget(adjust: { KeyPoster.media($0 ? 2 : 3) }, action: {}))
        .help("Works for displays that macOS can dim. Night Shift and True Tone are in Display Settings.")
    }
}

/// Processor, memory and network. The numbers are read only while this shows.
struct LoadReadings: View {
    let load: LoadStore
    let popover: String
    var body: some View {
        VStack(spacing: 0) {
            row("cpu", "Processor", load.processorText)
            row("memorychip", "Memory", load.memoryText)
            row("arrow.down", "Network in", load.receivedText)
            row("arrow.up", "Network out", load.sentText)
        }
        .onAppear { load.show(in: popover) }
    }
    private func row(_ symbol: String, _ name: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            RowSymbol(symbol).frame(width: Metrics.rowSymbol).foregroundStyle(.secondary)
            Text(name)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight)
        .accessibilityElement(children: .combine)
    }
}
