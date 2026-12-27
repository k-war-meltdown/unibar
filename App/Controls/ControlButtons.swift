import AppKit
import SwiftUI

/// Opens the popovers of the controls, from the bar or from the Controls popover.
@MainActor enum ControlPopover {
    static func controls(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)controls", from: anchor) { ControlsPage(app: app, popover: "\(prefix)controls") }
    }
    static func wifi(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)wifi", from: anchor) { WiFiPage(wifi: app.wifi) }
    }
    static func bluetooth(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)bluetooth", from: anchor) { BluetoothPage(bluetooth: app.bluetooth) }
    }
    static func sound(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)sound", from: anchor) { SoundPage(sound: app.sound) }
    }
    static func language(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)language", from: anchor) { LanguagePage(app: app) }
    }
    static func power(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)battery", from: anchor) { PowerPage(power: app.power) }
    }
    static func focus(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)focus", from: anchor) { FocusPage(focus: app.focus) }
    }
    static func load(_ app: AppState, _ prefix: String, _ anchor: Anchor) {
        PopoverCenter.shared.toggle("\(prefix)load", from: anchor) {
            PopoverPage(title: "This Mac", width: Metrics.narrow) { LoadReadings(load: app.load, popover: "\(prefix)load") }
        }
    }
}

/// UniBar's own buttons in the tray. Every one is as wide as an icon.
struct ControlButtons: View {
    let app: AppState
    let prefix: String
    private var metrics: Metrics { app.settings.metrics }

    /// One button can hold all controls. Sound, language and the networks are inside it.
    static func width(_ app: AppState) -> CGFloat {
        let m = app.settings.metrics, s = app.settings.value
        return m.trayButton * CGFloat((s.singleControls ? 5 : 1) + (app.power.hasBattery ? 1 : 0)) + (s.showLoad ? loadWidth(m) : 0)
    }
    /// The processor shows its number beside the symbol, as wide as the largest one.
    private static func loadWidth(_ m: Metrics) -> CGFloat { m.symbol + 18 + Metrics.width("100%") }

    var body: some View {
        let showsLoad = app.settings.value.showLoad
        HStack(spacing: 0) {
            if showsLoad {
                button("load", "Processor", app.load.processorText, width: Self.loadWidth(metrics), click: { ControlPopover.load(app, prefix, $0) }) {
                    HStack(spacing: 4) {
                        symbol("cpu")
                        Text(app.load.processorText).font(Font(Metrics.digitFont)).lineLimit(1).fixedSize()
                    }
                }
            }
            button("controls", "Controls", "", click: { ControlPopover.controls(app, prefix, $0) }) { symbol("switch.2") }
            if app.settings.value.singleControls { single }
            if app.power.hasBattery {
                button("battery", "Battery", "\(app.power.percent)%, \(app.power.state)", click: { ControlPopover.power(app, prefix, $0) },
                       secondary: { ItemMenu.battery(above: $0) }) { symbol(app.power.symbol) }
            }
        }
        .onChange(of: showsLoad, initial: true) { _, isOn in app.load.showInBar(isOn) }
    }

    /// The controls people use most, one button each.
    @ViewBuilder private var single: some View {
        button("wifi", "Wi-Fi", app.wifi.text, click: { ControlPopover.wifi(app, prefix, $0) },
               secondary: { ItemMenu.wifi(app, above: $0) }) {
            Image(systemName: app.wifi.symbol, variableValue: app.wifi.state.isConnected ? WiFiNetwork.bars(app.wifi.state.strength) : 1)
                .font(.system(size: metrics.symbol, weight: .medium))
        }
        button("bluetooth", "Bluetooth", app.bluetooth.text, click: { ControlPopover.bluetooth(app, prefix, $0) },
               secondary: { ItemMenu.bluetooth(app, above: $0) }) {
            BluetoothMark(height: metrics.symbol).opacity(app.bluetooth.isOn == false ? 0.4 : 1)
        }
        button("sound", "Sound", app.sound.text, click: { ControlPopover.sound(app, prefix, $0) },
               secondary: { ItemMenu.sound(app, above: $0) }, scroll: { delta, _ in app.sound.scroll(delta) },
               adjust: { app.sound.step(up: $0) }) { symbol(app.sound.symbol) }
        button("language", "Keyboard language", app.language.name, click: { ControlPopover.language(app, prefix, $0) },
               secondary: { ItemMenu.language(app, above: $0) }) {
            Text(app.language.shortName).font(.system(size: metrics.symbol - 2, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private func symbol(_ name: String) -> some View { Image(systemName: name).font(.system(size: metrics.symbol, weight: .medium)) }

    private func button(_ id: String, _ label: String, _ value: String, width: CGFloat? = nil, click: @escaping (Anchor) -> Void,
                        secondary: ((Anchor) -> Void)? = nil, scroll: ((CGFloat, Anchor) -> Void)? = nil, adjust: ((Bool) -> Void)? = nil,
                        @ViewBuilder content: () -> some View) -> some View {
        BarItem(id: prefix + id, label: label, value: value, hint: value.isEmpty ? label : "\(label): \(value)",
                width: width ?? metrics.trayButton, height: metrics.itemHeight,
                actions: ItemActions(click: click, secondary: secondary, scroll: scroll, adjust: adjust), content: content)
    }
}

/// Apple's own Bluetooth picture. It is not among the system symbols.
struct BluetoothMark: View {
    var height: CGFloat = 14
    var body: some View {
        Image(nsImage: NSImage(named: NSImage.bluetoothTemplateName) ?? NSImage()).renderingMode(.template).resizable().scaledToFit()
            .frame(height: height)
    }
}
