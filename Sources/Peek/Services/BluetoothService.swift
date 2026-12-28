import AppKit
import CoreBluetooth
import IOBluetooth

/// Paired Bluetooth devices with one-tap connect/disconnect. The panel shows the headphones used most
/// recently plus whatever is switched on in Settings.
///
/// macOS keeps no usable history (`recentDevices` is empty, `recentAccessDate` is always "now"), so
/// Peek remembers by itself when it last saw each device connected.
/// Connection changes arrive as IOBluetooth notifications; nothing is polled.
@Observable
final class BluetoothService {
    enum Access: Equatable { case unknown, allowed, denied, poweredOff }

    struct Device: Identifiable, Equatable {
        let id: String
        let name: String
        let symbol: String
        let isHeadphones: Bool
        var isConnected: Bool
        var battery: Int?
        var isBusy: Bool
    }

    private(set) var access: Access = .unknown
    /// Every paired device: connected first, then the most recently used.
    private(set) var paired: [Device] = []

    /// What the panel shows.
    var devices: [Device] { Self.panelDevices(paired, choices: settings.bluetoothChoices) }
    var isBusy: Bool { paired.contains(where: \.isBusy) }

    private static let automaticLimit = 5
    private static let lastUsedKey = "bluetoothLastUsed"

    @ObservationIgnored private let settings: Settings
    /// Address → when the device was last seen connected (seconds since 1970).
    @ObservationIgnored private var lastUsed: [String: Double]
    @ObservationIgnored private var panelOpen = false
    @ObservationIgnored private var settingsOpen = false
    @ObservationIgnored private var loadedOnce = false
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var observer: Observer?
    @ObservationIgnored private var connectNotification: IOBluetoothUserNotification?
    @ObservationIgnored private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    @ObservationIgnored private var busyTimeouts: [String: Task<Void, Never>] = [:]

    init(settings: Settings) {
        self.settings = settings
        lastUsed = UserDefaults.standard.dictionary(forKey: Self.lastUsedKey) as? [String: Double] ?? [:]
    }

    /// The headphones used most recently, plus devices switched on by hand, minus those switched off.
    /// Hand-picked devices come on top of the automatic ones, so adding one never pushes another out.
    static func panelDevices(_ paired: [Device], choices: [String: Bool]) -> [Device] {
        let automatic = paired.filter { $0.isHeadphones && choices[$0.id] == nil }.prefix(automaticLimit)
        let shown = Set(automatic.map(\.id))
        return paired.filter { choices[$0.id] == true || shown.contains($0.id) }
    }

    /// Connected first, then the most recently used; devices never seen in use go last, by name.
    static func byActivity(_ devices: [Device], lastUsed: [String: Double]) -> [Device] {
        devices.sorted { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            let (left, right) = (lastUsed[lhs.id] ?? 0, lastUsed[rhs.id] ?? 0)
            if left != right { return left > right }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// Called at launch: from then on every connection is remembered, even with the panel closed.
    /// Costs nothing between events. Does nothing until Bluetooth access was granted, so the
    /// permission prompt still appears in context, on the first panel open.
    func startTracking() {
        guard CBManager.authorization == .allowedAlways else { return }
        listenForConnections()
        loadedOnce = true
        refresh() // the first panel open already has its list
    }

    /// Called every time the panel opens.
    func activate() {
        panelOpen = true
        guard isAllowed() else { return }
        refreshTask?.cancel()
        if loadedOnce {
            // The previous list is on screen already; re-read it once the panel has opened, so the
            // synchronous IOBluetooth calls never delay the reaction to the pointer.
            refreshTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, let self else { return }
                self.listenForConnections()
                self.refresh()
            }
        } else {
            loadedOnce = true
            listenForConnections()
            refresh()
        }
    }

    /// Called when the panel closes.
    func deactivate() {
        panelOpen = false
        refreshTask?.cancel()
        refreshTask = nil
        stopWatchingIfUnused()
    }

    /// Called when the Settings window opens or comes back to the front.
    func settingsShown() {
        settingsOpen = true
        guard isAllowed() else { return }
        loadedOnce = true
        listenForConnections()
        refresh()
    }

    func settingsClosed() {
        settingsOpen = false
        stopWatchingIfUnused()
    }

    /// Switches a device on or off in the panel by hand.
    func setShown(_ shown: Bool, _ device: Device) {
        var choices = settings.bluetoothChoices
        choices[device.id] = shown ? true : nil
        // Remember "off" only for a device that would otherwise appear by itself.
        if !shown, device.isHeadphones { choices[device.id] = false }
        settings.bluetoothChoices = choices
    }

    func toggle(_ device: Device) {
        guard let index = paired.firstIndex(where: { $0.id == device.id }),
              !paired[index].isBusy,
              let bt = IOBluetoothDevice(addressString: device.id)
        else { return }

        paired[index].isBusy = true
        armBusyTimeout(for: device.id)
        if bt.isConnected() {
            // Blocks until the device is gone, so let the spinner appear first.
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                bt.closeConnection()
            }
        } else {
            // Asynchronous: completion arrives in Observer.connectionComplete(_:status:).
            if bt.openConnection(observer) != kIOReturnSuccess {
                setBusy(false, for: device.id)
            }
        }
    }

    func openSystemSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!
        NSWorkspace.shared.open(url)
    }

    /// System Settings → Bluetooth, where new devices are paired.
    func openPairing() {
        let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!
        NSWorkspace.shared.open(url)
    }

    // MARK: - Private

    private var isWatched: Bool { panelOpen || settingsOpen }

    private func isAllowed() -> Bool {
        switch CBManager.authorization {
        case .denied, .restricted:
            if access != .denied { access = .denied }
            return false
        default:
            return true
        }
    }

    /// Registers for connections, anew every time the list is shown, so live updates never depend on
    /// a registration made hours ago (sleep, Bluetooth switched off and on).
    private func listenForConnections() {
        let observer = self.observer ?? Observer(owner: self)
        self.observer = observer
        connectNotification?.unregister()
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: observer, selector: #selector(Observer.deviceConnected(_:device:)))
    }

    /// Disconnections only matter while the list is on screen.
    private func stopWatchingIfUnused() {
        guard !isWatched else { return }
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
    }

    /// Remembers that these devices are in use now. Rewritten at most once a minute per device.
    private func markUsed(_ addresses: [String]) {
        let now = Date().timeIntervalSince1970
        let stale = addresses.filter { now - (lastUsed[$0] ?? 0) > 60 }
        guard !stale.isEmpty else { return }
        stale.forEach { lastUsed[$0] = now }
        UserDefaults.standard.set(lastUsed, forKey: Self.lastUsedKey)
    }

    private func refresh() {
        if IOBluetoothHostController.default()?.powerState != kBluetoothHCIPowerStateON {
            let next: Access = CBManager.authorization == .denied ? .denied : .poweredOff
            if access != next { access = next }
            if !paired.isEmpty { paired = [] }
            return
        }
        let known = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let nextAccess: Access
        if known.isEmpty, CBManager.authorization != .allowedAlways {
            nextAccess = CBManager.authorization == .denied ? .denied : .unknown
        } else {
            nextAccess = .allowed
        }
        if access != nextAccess { access = nextAccess }

        let busy = Set(paired.filter(\.isBusy).map(\.id))
        let found = known
            .compactMap { bt -> Device? in
                guard let address = bt.addressString else { return nil }
                let name = bt.name ?? bt.nameOrAddress ?? "Без имени"
                let connected = bt.isConnected()
                if connected, isWatched, disconnectNotifications[address] == nil, let observer {
                    disconnectNotifications[address] = bt.register(
                        forDisconnectNotification: observer,
                        selector: #selector(Observer.deviceDisconnected(_:device:)))
                }
                return Device(
                    id: address, name: name, symbol: Self.symbol(for: bt, name: name),
                    isHeadphones: Self.isHeadphones(bt),
                    isConnected: connected,
                    battery: connected ? Self.battery(of: bt) : nil,
                    isBusy: busy.contains(address))
            }
        markUsed(found.filter(\.isConnected).map(\.id))
        let next = Self.byActivity(found, lastUsed: lastUsed)
        if next != paired { paired = next }
    }

    /// Main-actor side of every IOBluetooth callback (they arrive on IOBluetooth's own queue).
    fileprivate func connectionChanged(address: String?, disconnected: Bool) {
        let connected = address.flatMap { IOBluetoothDevice(addressString: $0) }?.isConnected() ?? false
        // A device that just disconnected was in use until now; a failed attempt to connect is not use.
        if let address, connected || disconnected { markUsed([address]) }
        guard isWatched || isBusy else { return }
        if let address {
            setBusy(false, for: address)
            if disconnected {
                // The disconnect callback already unregistered itself.
                disconnectNotifications.removeValue(forKey: address)
            } else if !connected {
                disconnectNotifications.removeValue(forKey: address)?.unregister()
            }
        }
        refresh()
    }

    private func setBusy(_ busy: Bool, for id: String) {
        if !busy { busyTimeouts.removeValue(forKey: id)?.cancel() }
        if let index = paired.firstIndex(where: { $0.id == id }) {
            paired[index].isBusy = busy
        }
    }

    private func armBusyTimeout(for id: String) {
        busyTimeouts[id]?.cancel()
        busyTimeouts[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard !Task.isCancelled else { return }
            self?.setBusy(false, for: id)
            self?.refresh()
        }
    }

    /// Audio major class with headset / hands-free / headphones minor class.
    /// Speakers and everything else never appear by themselves, only when added in Settings.
    private static func isHeadphones(_ device: IOBluetoothDevice) -> Bool {
        let major = device.deviceClassMajor
        let minor = device.deviceClassMinor
        if major == 0x04 { return [0x01, 0x02, 0x06].contains(minor) }
        let name = (device.name ?? "").lowercased()
        return ["airpods", "buds", "freeclip", "headphone", "beats"].contains { name.contains($0) }
    }

    private static func symbol(for device: IOBluetoothDevice, name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpods.max" }
        if lower.contains("airpods pro") { return "airpods.pro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("buds") || lower.contains("clip") { return "earbuds" }
        if isHeadphones(device) { return "headphones" }
        switch device.deviceClassMajor {
        case 0x01: return "laptopcomputer"
        case 0x02: return "iphone"
        case 0x04: return "hifispeaker.fill"
        case 0x05: // peripherals: the two high bits of the minor class are keyboard / pointing device
            if device.deviceClassMinor & 0x10 != 0 { return "keyboard" }
            if device.deviceClassMinor & 0x20 != 0 { return "computermouse" }
            return "gamecontroller"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    /// Battery levels exposed by IOBluetooth for AirPods/HFP devices. Optional and best-effort.
    private static func battery(of device: IOBluetoothDevice) -> Int? {
        let keys = ["batteryPercentSingle", "batteryPercentCombined", "batteryPercentLeft", "batteryPercentRight"]
        var values: [Int] = []
        for key in keys where device.responds(to: NSSelectorFromString(key)) {
            if let value = device.value(forKey: key) as? Int, value > 0, value <= 100 {
                if key == "batteryPercentSingle" || key == "batteryPercentCombined" { return value }
                values.append(value)
            }
        }
        return values.min()
    }

    /// Objective-C target for IOBluetooth callbacks.
    ///
    /// On macOS 26 IOBluetooth delivers these on its private coordinator queue, not the main thread
    /// (and registering for connect notifications fires immediately for already-connected devices).
    /// So this class is explicitly nonisolated: it only reads the address and hops to the main actor.
    nonisolated private final class Observer: NSObject, @unchecked Sendable {
        weak var owner: BluetoothService?

        init(owner: BluetoothService) { self.owner = owner }

        @objc func deviceConnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            forward(address: device.addressString, disconnected: false)
        }

        @objc func deviceDisconnected(_ note: IOBluetoothUserNotification, device: IOBluetoothDevice) {
            note.unregister()
            forward(address: device.addressString, disconnected: true)
        }

        @objc func connectionComplete(_ device: IOBluetoothDevice, status: IOReturn) {
            forward(address: device.addressString, disconnected: false)
        }

        private func forward(address: String?, disconnected: Bool) {
            Task { @MainActor [weak self] in
                self?.owner?.connectionChanged(address: address, disconnected: disconnected)
            }
        }
    }
}
