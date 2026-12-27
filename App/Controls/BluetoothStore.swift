import CoreBluetooth
import IOBluetooth
import IOKit
import Observation

/// One device that is paired with this Mac.
struct BluetoothDevice: Sendable, Identifiable, Equatable {
    var id: String          // its address
    var name: String
    var isConnected: Bool
    var symbol: String
}

/// Hears about Bluetooth itself and about devices that come and go. Passes everything on to the main thread.
@MainActor private final class BluetoothWatcher: NSObject, CBCentralManagerDelegate {
    private let changed: () -> Void
    private var notes: [String: IOBluetoothUserNotification] = [:]
    init(changed: @escaping () -> Void) { self.changed = changed }

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) { MainActor.assumeIsolated { changed() } }

    func watchDevices() {
        guard notes["all"] == nil else { return }
        notes["all"] = IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(connected(_:device:)))
    }

    // macOS calls these two on a queue of its own, so only the address goes on to the main thread.
    @objc nonisolated private func connected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address: String = device.addressString ?? ""
        Task { @MainActor in came(address) }
    }

    @objc nonisolated private func disconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address: String = device.addressString ?? ""
        Task { @MainActor in left(address) }
    }

    private func came(_ address: String) {
        guard notes["all"] != nil else { return }       // stopped in the meantime
        notes.removeValue(forKey: address)?.unregister()
        notes[address] = IOBluetoothDevice(addressString: address)?
            .register(forDisconnectNotification: self, selector: #selector(disconnected(_:device:)))
        changed()
    }

    private func left(_ address: String) {
        guard notes["all"] != nil else { return }
        notes.removeValue(forKey: address)?.unregister()
        changed()
    }

    func stop() {
        notes.values.forEach { $0.unregister() }
        notes = [:]
    }
}

/// Whether Bluetooth is on, and the paired devices.
@MainActor @Observable final class BluetoothStore {
    private(set) var access = CBManager.authorization
    private(set) var isOn: Bool?            // nil while UniBar may not know
    private(set) var devices: [BluetoothDevice] = []
    private(set) var busy: Set<String> = []
    private(set) var problem: String?
    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var watcher: BluetoothWatcher?
    @ObservationIgnored private var isRunning = false

    func start() {
        guard !isRunning else { return }
        isRunning = true
        access = CBManager.authorization
        if access == .allowedAlways { connectToMac() }      // anything else would make macOS ask right away
    }

    func stop() {
        isRunning = false
        watcher?.stop()
        central?.delegate = nil
        central = nil
        watcher = nil
    }

    /// Lets macOS ask the user. Called only from the button that explains why.
    func askForAccess() { connectToMac() }

    private func connectToMac() {
        guard central == nil else { return }
        let watcher = BluetoothWatcher { [weak self] in self?.refresh() }
        self.watcher = watcher
        central = CBCentralManager(delegate: watcher, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func refresh() {
        if access != CBManager.authorization { access = CBManager.authorization }
        guard isRunning, access == .allowedAlways, let central else { return }
        let power: Bool? = central.state == .poweredOn ? true : central.state == .poweredOff ? false : nil
        if power != isOn { isOn = power }
        watcher?.watchDevices()
        let paired = isOn == true ? IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [] : []
        let found = paired.map { device in
            BluetoothDevice(id: device.addressString ?? "", name: device.nameOrAddress ?? "Unknown device", isConnected: device.isConnected(),
                            symbol: Self.symbol(major: Int(device.deviceClassMajor), minor: Int(device.deviceClassMinor)))
        }.sorted { ($0.isConnected ? 0 : 1, $0.name) < ($1.isConnected ? 0 : 1, $1.name) }
        if found != devices { devices = found }
    }

    /// Connects or disconnects. Both can take many seconds.
    func toggle(_ device: BluetoothDevice) {
        guard !busy.contains(device.id) else { return }
        busy.insert(device.id)
        problem = nil
        let address = device.id, connect = !device.isConnected
        Task {
            let isDone = await ControlWork.run { () -> Bool in
                guard let device = IOBluetoothDevice(addressString: address) else { return false }
                return (connect ? device.openConnection() : device.closeConnection()) == kIOReturnSuccess
            }
            busy.remove(address)
            if !isDone { problem = connect ? "“\(device.name)” did not connect. Is it on and near?" : "“\(device.name)” did not disconnect." }
            refresh()
        }
    }

    /// The numbers are the device classes of the Bluetooth standard.
    private static func symbol(major: Int, minor: Int) -> String {
        switch major {
        case 1: "desktopcomputer"
        case 2: "iphone"
        case 4: "headphones"
        case 5: minor & 0x10 != 0 ? "keyboard" : minor & 0x20 != 0 ? "computermouse" : "gamecontroller"
        default: "wave.3.right"
        }
    }

    var connected: [BluetoothDevice] { devices.filter(\.isConnected) }
    var text: String {
        switch isOn {
        case nil: return access == .allowedAlways ? "Not available" : "Not shown yet"
        case false?: return "Off"
        case true?: return connected.isEmpty ? "On" : connected.count == 1 ? connected[0].name : "\(connected.count) devices"
        }
    }
}
