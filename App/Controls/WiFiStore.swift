import CoreLocation
import CoreWLAN
import Observation
import UniBarCore

/// One network that is in reach.
struct WiFiNetwork: Sendable, Identifiable, Equatable {
    var name: String
    var strength: Int       // in dBm: -50 is strong, -80 is weak
    var isOpen: Bool
    var isKnown: Bool
    var id: String { name }
    var bars: Double { WiFiNetwork.bars(strength) }
    static func bars(_ strength: Int) -> Double { min(1, max(0.1, Double(strength + 90) / 40)) }
}

/// Hears about Wi-Fi changes on a thread that macOS chooses.
private final class WiFiWatcher: NSObject, CWEventDelegate {
    private let changed: @MainActor @Sendable () -> Void
    init(changed: @escaping @MainActor @Sendable () -> Void) { self.changed = changed }
    private func tell() { let changed = changed; Task { @MainActor in changed() } }
    func powerStateDidChangeForWiFiInterface(withName interfaceName: String) { tell() }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { tell() }
    func linkDidChangeForWiFiInterface(withName interfaceName: String) { tell() }
    func linkQualityDidChangeForWiFiInterface(withName interfaceName: String, rssi: Int, transmitRate: Double) { tell() }
}

/// Hears about the Location permission, which macOS wants before it gives out network names.
private final class LocationWatcher: NSObject, CLLocationManagerDelegate {
    private let changed: @MainActor @Sendable () -> Void
    init(changed: @escaping @MainActor @Sendable () -> Void) { self.changed = changed }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let changed = changed
        MainActor.assumeIsolated { changed() }
    }
}

/// The state of Wi-Fi and the networks around.
@MainActor @Observable final class WiFiStore {
    /// What the Wi-Fi hardware says now.
    struct State: Sendable, Equatable {
        var exists = false
        var isOn = false
        var isConnected = false
        var name: String?           // nil without the Location permission
        var strength = 0
    }
    enum JoinResult: Sendable { case joined, needsSettings }

    private(set) var state = State()
    private(set) var networks: [WiFiNetwork] = []
    private(set) var isScanning = false
    private(set) var joining: String?
    private(set) var problem: String?
    private(set) var location = CLAuthorizationStatus.notDetermined
    /// macOS was asked for the permission, and has not told the answer yet.
    private(set) var isAsking = false
    /// How many Wi-Fi pages are open. An old one can still fade out while the next one is there.
    @ObservationIgnored var pages = 0
    private var isShowing: Bool { pages > 0 }
    @ObservationIgnored private var foundAt = Date.distantPast
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var watcher: WiFiWatcher?
    @ObservationIgnored private var locationWatcher: LocationWatcher?
    @ObservationIgnored private var manager: CLLocationManager?

    var mayShowNames: Bool { location == .authorizedAlways }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        let watcher = WiFiWatcher { [weak self] in self?.refresh() }
        self.watcher = watcher
        let client = CWWiFiClient.shared()
        client.delegate = watcher
        for event in [CWEventType.powerDidChange, .ssidDidChange, .linkDidChange, .linkQualityDidChange] { try? client.startMonitoringEvent(with: event) }

        let locationWatcher = LocationWatcher { [weak self] in self?.locationChanged() }
        self.locationWatcher = locationWatcher
        let manager = CLLocationManager()       // does not ask for anything yet
        manager.delegate = locationWatcher
        self.manager = manager
        location = manager.authorizationStatus
        refresh()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        let client = CWWiFiClient.shared()
        try? client.stopMonitoringAllEvents()
        client.delegate = nil
        watcher = nil
        manager?.delegate = nil
        manager = nil
        locationWatcher = nil
    }

    /// Lets macOS ask the user. Called only while the page that explains why is open.
    func askForNames() {
        isAsking = true
        manager?.requestWhenInUseAuthorization()
    }

    private func locationChanged() {
        guard let manager else { return }
        location = manager.authorizationStatus
        if location != .notDetermined { isAsking = false }
        look()
    }

    func refresh() {
        Task {
            let wasOn = state.isOn
            await readState()
            if !wasOn, state.isOn, isShowing { scan() }         // switched on somewhere else
        }
    }

    private func readState() async {
        let new = await ControlWork.run { Self.read() }
        if new != state { state = new }
    }

    /// Reads the state first, so the search never depends on an old one.
    func look() {
        Task {
            await readState()
            guard isShowing else { return }
            // Asked once for each start of UniBar. The page behind the question says why, and its button asks again.
            if state.isOn, location == .notDetermined, !isAsking { askForNames() }
            scan()
        }
    }

    /// `failed` is for places that do not show `problem` themselves.
    func setPower(_ on: Bool, failed: ((String) -> Void)? = nil) {
        problem = nil
        state.isOn = on
        Task {
            let isDone = await ControlWork.run { () -> Bool in
                do { try CWWiFiClient.shared().interface()?.setPower(on); return true } catch { return false }
            }
            if !isDone {
                let text = "macOS did not let UniBar switch Wi-Fi."
                problem = text
                failed?(text)
            }
            await readState()
            if on, isDone { look() }
        }
    }

    func scan() {
        guard !isScanning, state.isOn, mayShowNames else { return }
        isScanning = true
        problem = nil
        // The last list stays while the new one is made, also when Wi-Fi was off for a moment. An old one says nothing any more.
        if foundAt.timeIntervalSinceNow < -120, !networks.isEmpty { networks = [] }
        Task {
            var found = await ControlWork.run { Self.search() }, tries = 1
            while isShowing, let pause = WiFiRule.pause(found: found?.count, tries: tries, isOn: state.isOn) {
                try? await Task.sleep(for: .seconds(pause))
                found = await ControlWork.run { Self.search() }
                tries += 1
            }
            isScanning = false
            // Also when Wi-Fi was switched off in the meantime: a search takes 5 seconds, and the list is there at once when it is on again.
            if let found, !found.isEmpty { (networks, foundAt) = (found, .now) } else if state.isOn, found == nil {
                problem = "Could not look for networks. Try again in a moment."
            }
        }
    }

    /// Joins open networks. For the others Apple's own page opens, because only macOS can use the saved passwords.
    func join(_ network: WiFiNetwork) {
        guard joining == nil else { return }
        problem = nil
        guard WiFiRule.press(isOpen: network.isOpen, isKnown: network.isKnown, isCurrent: network.name == state.name) == .join else {
            SettingsPage.wifi.open()
            return
        }
        joining = network.name
        let name = network.name
        Task {
            let result = await ControlWork.run { Self.connect(to: name) }
            joining = nil
            if result == .needsSettings { problem = "“\(name)” did not accept the connection. Join it in Wi-Fi Settings." }
            refresh()
        }
    }

    // MARK: These wait for the hardware, so they never run on the main thread

    private nonisolated static func read() -> State {
        guard let port = CWWiFiClient.shared().interface() else { return State() }
        let name = port.ssid(), isOn = port.powerOn()
        return State(exists: true, isOn: isOn, isConnected: isOn && (name != nil || port.transmitRate() > 0), name: name,
                     strength: port.rssiValue() / 5 * 5)        // in steps, so the bar is not drawn again for every small change
    }

    private nonisolated static func search() -> [WiFiNetwork]? {
        guard let port = CWWiFiClient.shared().interface(), let found = try? port.scanForNetworks(withSSID: nil) else { return nil }
        let profiles = port.configuration()?.networkProfiles.array ?? []
        let known = Set(profiles.compactMap { ($0 as? CWNetworkProfile)?.ssid })
        let open = [0, 14, 15].compactMap { CWSecurity(rawValue: $0) }      // no security, and the two kinds of open networks with encryption
        var best: [String: WiFiNetwork] = [:]
        for network in found {
            guard let name = network.ssid, !name.isEmpty, best[name].map({ $0.strength < network.rssiValue }) ?? true else { continue }
            best[name] = WiFiNetwork(name: name, strength: network.rssiValue, isOpen: open.contains { network.supportsSecurity($0) },
                                     isKnown: known.contains(name))
        }
        return best.values.sorted { ($0.isKnown ? 0 : 1, -$0.strength, $0.name) < ($1.isKnown ? 0 : 1, -$1.strength, $1.name) }
    }

    private nonisolated static func connect(to name: String) -> JoinResult {
        guard let port = CWWiFiClient.shared().interface() else { return .needsSettings }
        let recent = port.cachedScanResults()?.filter { $0.ssid == name }.max { $0.rssiValue < $1.rssiValue }
        guard let network = recent ?? (try? port.scanForNetworks(withName: name))?.first else { return .needsSettings }
        do { try port.associate(to: network, password: nil); return .joined } catch { return .needsSettings }
    }

    // MARK: Words and symbols

    /// The networks for the list, with the one in use first.
    var shown: [WiFiNetwork] {
        WiFiRule.order(networks.map(\.name), current: state.isConnected ? state.name : nil).map { name in
            networks.first { $0.name == name } ?? WiFiNetwork(name: name, strength: state.strength, isOpen: false, isKnown: true)
        }
    }

    var symbol: String { !state.isOn ? "wifi.slash" : state.isConnected ? "wifi" : "wifi.exclamationmark" }
    var text: String {
        if !state.exists { return "No Wi-Fi on this Mac" }
        return !state.isOn ? "Off" : !state.isConnected ? "Not connected" : state.name ?? "Connected"
    }
}
