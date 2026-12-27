import CoreBluetooth
import CoreLocation
import SwiftUI

/// Networks in reach, and the switch for Wi-Fi.
struct WiFiPage: View {
    let wifi: WiFiStore
    var back: (() -> Void)?

    var body: some View {
        PopoverPage(title: "Wi-Fi", back: back) {
            if !wifi.state.isOn {
                PopoverNote(wifi.state.exists ? "Wi-Fi is off." : "This Mac has no Wi-Fi.")
            } else if wifi.mayShowNames { list } else { permission }
            if let problem = wifi.problem { PopoverNote(problem, isProblem: true) }
            PopoverLine()
            PopoverRow("Wi-Fi Settings…", symbol: "gearshape") { SettingsPage.wifi.open() }
        } end: {
            Toggle("Wi-Fi", isOn: Binding(get: { wifi.state.isOn }, set: { wifi.setPower($0) }))
                .labelsHidden().toggleStyle(.switch).controlSize(.small).disabled(!wifi.state.exists)
                .modifier(KeyTarget(isEnabled: wifi.state.exists) { wifi.setPower(!wifi.state.isOn) })
        }
        .onAppear { wifi.pages += 1; wifi.look() }
        .onDisappear { wifi.pages -= 1 }
    }

    /// The list keeps its size while networks come and go, so nothing moves under the pointer.
    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                PopoverHeading("Networks")
                Spacer()
                Group {
                    if wifi.isScanning { ProgressView().controlSize(.small) } else {
                        Button { wifi.scan() } label: {
                            Image(systemName: "arrow.clockwise").foregroundStyle(.secondary).frame(width: 22, height: 22).contentShape(.rect)
                        }
                            .buttonStyle(.plain).help("Search again").accessibilityLabel("Search again").modifier(KeyTarget { wifi.scan() })
                    }
                }
                .frame(width: 22, height: 22).padding(.trailing, 4)
            }
            .frame(height: Metrics.rowHeight)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(wifi.shown) { network in
                        PopoverRow(title: network.name, detail: wifi.joining == network.name ? "Joining…" : detail(network),
                                   isSelected: network.name == wifi.state.name, isEnabled: wifi.joining == nil) {
                            wifi.join(network)
                        } lead: { Image(systemName: "wifi", variableValue: network.bars).font(.system(size: 14, weight: .medium)) }
                    }
                    if wifi.shown.isEmpty { PopoverNote(wifi.isScanning ? "Looking for networks…" : "No networks found").frame(maxWidth: .infinity, alignment: .leading) }
                }
            }
            .frame(height: 7 * Metrics.rowHeight)
        }
    }

    private func detail(_ network: WiFiNetwork) -> String {
        network.name == wifi.state.name ? "Connected" : network.isOpen ? "Open" : network.isKnown ? "Join in Settings" : "Needs password"
    }

    @ViewBuilder private var permission: some View {
        PopoverNote("macOS needs Location access to show network names. UniBar does not store your location.")
        if wifi.location == .notDetermined {
            PopoverButton("Show Network Names…") { wifi.askForNames() }
        }
        if wifi.location != .notDetermined || wifi.isAsking { PopoverButton("Open Location Settings…") { SettingsPage.location.open() } }
    }
}

/// Paired devices. Pressing one connects or disconnects it.
struct BluetoothPage: View {
    let bluetooth: BluetoothStore
    var back: (() -> Void)?

    var body: some View {
        PopoverPage(title: "Bluetooth", back: back) {
            switch bluetooth.access {
            case .allowedAlways: list
            case .notDetermined:
                PopoverNote("See and connect your paired devices.")
                PopoverButton("Show My Devices…") { bluetooth.askForAccess() }
            default:
                PopoverNote("UniBar has no access to Bluetooth.")
                PopoverButton("Open Bluetooth Access Settings…") { SettingsPage.bluetoothAccess.open() }
            }
            if let problem = bluetooth.problem { PopoverNote(problem, isProblem: true) }
            PopoverLine()
            PopoverRow(bluetooth.isOn == false ? "Turn On in Settings…" : "Bluetooth Settings…", symbol: "gearshape") { SettingsPage.bluetooth.open() }
                .help("macOS lets only its own settings switch Bluetooth")
        } end: {
            Text(bluetooth.isOn == nil ? "" : bluetooth.isOn == true ? "On" : "Off").foregroundStyle(.secondary)
        }
        .onAppear { bluetooth.refresh() }
    }

    @ViewBuilder private var list: some View {
        if bluetooth.devices.isEmpty { PopoverNote(bluetooth.isOn == true ? "No paired devices" : "Turn on Bluetooth to see your devices.") } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(bluetooth.devices) { device in
                        let isBusy = bluetooth.busy.contains(device.id)
                        PopoverRow(device.name, symbol: device.symbol,
                                   detail: isBusy ? (device.isConnected ? "Disconnecting…" : "Connecting…") : device.isConnected ? "Connected" : "",
                                   isEnabled: !isBusy) { bluetooth.toggle(device) }
                    }
                }
            }
            .frame(height: CGFloat(min(bluetooth.devices.count, 8)) * Metrics.rowHeight)
        }
    }
}

/// Volume, outputs and inputs.
struct SoundPage: View {
    let sound: SoundStore
    var back: (() -> Void)?

    var body: some View {
        let rows = max(sound.outputs.count, 1) + max(sound.inputs.count, 1) + (sound.inputLevel == nil ? 0 : 1)
        PopoverPage(title: "Sound", back: back) {
            VolumeSlider(sound: sound)
            if let problem = sound.problem { PopoverNote(problem, isProblem: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    PopoverHeading("Output")
                    ForEach(sound.outputs) { device in
                        PopoverRow(device.name, symbol: device.symbol, isSelected: device.id == sound.output) { sound.choose(device, forInput: false) }
                    }
                    if sound.outputs.isEmpty { PopoverNote("No speakers or headphones") }
                    PopoverHeading("Input")
                    if let level = sound.inputLevel {
                        HStack(spacing: 8) {
                            RowSymbol("mic.fill").frame(width: Metrics.rowSymbol)
                            Slider(value: Binding(get: { sound.inputLevel ?? 0 }, set: { sound.setInputLevel($0) }), in: 0...1)
                                .controlSize(.small).accessibilityLabel("Input volume")
                            Text(level.formatted(.percent.precision(.fractionLength(0)))).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .trailing).accessibilityHidden(true)
                        }
                        .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight).help("Input volume")
                        .modifier(KeyTarget(adjust: { sound.setInputLevel(level + ($0 ? 1 : -1) / 16) }, action: {}))
                    }
                    ForEach(sound.inputs) { device in
                        PopoverRow(device.name, symbol: device.symbol, isSelected: device.id == sound.input) { sound.choose(device, forInput: true) }
                    }
                    if sound.inputs.isEmpty { PopoverNote("No microphone") }
                }
            }
            .frame(height: min(CGFloat(rows) * Metrics.rowHeight + 54, 320))
            PopoverLine()
            PopoverRow("Sound Settings…", symbol: "gearshape") { SettingsPage.sound.open() }
        } end: {
            if let device = sound.outputs.first(where: { $0.id == sound.output }) {
                Text(device.name).font(.callout).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(device.name)
            }
        }
    }
}

/// Charge and time left.
struct PowerPage: View {
    let power: PowerStore
    var body: some View {
        PopoverPage(title: "Battery", width: Metrics.narrow) {
            HStack(spacing: 8) {
                RowSymbol(power.symbol).frame(width: Metrics.rowSymbol)
                Text("\(power.percent)%").monospacedDigit()
                Spacer()
                Text(power.state).foregroundStyle(.secondary)
            }
            .padding(.horizontal, Metrics.rowSide).frame(height: Metrics.rowHeight)
            PopoverLine()
            PopoverRow("Battery Settings…", symbol: "gearshape") { SettingsPage.battery.open() }
        }
    }
}

/// The keyboard languages, and the emoji viewer.
struct LanguagePage: View {
    let app: AppState
    var body: some View {
        PopoverPage(title: "Keyboard", width: Metrics.narrow) {
            ForEach(app.language.sources) { source in
                PopoverRow(title: source.name, isSelected: source.id == app.language.current) {
                    PopoverCenter.shared.close()
                    app.language.select(source)
                } lead: { Text(source.short).font(.subheadline.weight(.semibold)) }
            }
            PopoverLine()
            PopoverRow("Emoji & Symbols", symbol: "face.smiling") { app.language.showEmoji(app.menus) }
            PopoverRow("Keyboard Settings…", symbol: "gearshape") { SettingsPage.keyboard.open() }
        }
    }
}

/// The state of Focus, and the user's shortcuts that change it.
struct FocusPage: View {
    let focus: FocusStore
    var back: (() -> Void)?
    @State private var isChoosing = false

    var body: some View {
        PopoverPage(title: "Focus", back: back) {
            if focus.access == .notDetermined {
                PopoverRow("Show Whether a Focus Is On…", symbol: "moon") { focus.askForState() }.help("macOS asks you once")
            }
            if isChoosing { choices } else { shortcuts }
            if let problem = focus.problem { PopoverNote(problem, isProblem: true) }
            PopoverLine()
            PopoverRow(isChoosing ? "Done" : "Choose Shortcuts…", symbol: isChoosing ? "checkmark" : "square.stack.3d.up") {
                isChoosing.toggle()
                if isChoosing { Task { await focus.loadShortcuts() } }
            }
            PopoverRow("Focus Settings…", symbol: "gearshape") { SettingsPage.focus.open() }
        } end: { Text(focus.text).foregroundStyle(.secondary) }
        .onAppear { focus.refresh() }
    }

    @ViewBuilder private var shortcuts: some View {
        if focus.chosen.isEmpty { PopoverNote("In the Shortcuts app, make a shortcut with “Set Focus”. Then choose it here.") }
        ForEach(focus.chosen, id: \.self) { name in
            PopoverRow(name, symbol: "moon", detail: focus.running == name ? "Running…" : "", isEnabled: focus.running == nil) { focus.run(name) }
        }
    }

    @ViewBuilder private var choices: some View {
        if focus.available.isEmpty { PopoverNote(focus.isLoading ? "Reading your shortcuts…" : "You have no shortcuts yet.") } else {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(focus.available, id: \.self) { name in
                        PopoverRow(name, symbol: "square.stack.3d.up", isSelected: focus.chosen.contains(name)) { focus.choose(name) }
                    }
                }
            }
            .frame(height: CGFloat(min(focus.available.count, 8)) * Metrics.rowHeight)
        }
    }
}
