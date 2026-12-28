import AppKit

enum IndicatorStyle: String, CaseIterable, Identifiable {
    case rim, edge, led, line, glow, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .rim: "Кайма"
        case .edge: "Подсветка"
        case .led: "Огонёк"
        case .line: "Линия"
        case .glow: "Свечение"
        case .none: "Ничего"
        }
    }

    /// Drawn under the black island (it shows only around it) rather than on top.
    var drawsBelowIsland: Bool { self == .rim || self == .glow }
    /// Extends the black shape to the right of the notch to host a dot.
    var usesEar: Bool { self == .led }
}

enum GlassStyle: String, CaseIterable, Identifiable {
    case regular, clear

    var id: String { rawValue }
    var title: String { self == .regular ? "Стекло" : "Прозрачное" }

    var glass: NSGlassEffectView.Style { self == .regular ? .regular : .clear }
}

/// How the open panel meets the camera notch.
enum TopStyle: String, CaseIterable, Identifiable {
    case melt, glass, band

    var id: String { rawValue }

    var title: String {
        switch self {
        case .melt: "Плавно"
        case .glass: "Стекло"
        case .band: "Полоса"
        }
    }
}

extension Notification.Name {
    /// Posted when a setting that affects window placement changes.
    static let peekLayoutChanged = Notification.Name("PeekLayoutChanged")
}

/// User preferences, persisted in the app's defaults domain. No other files are written.
@Observable
final class Settings {
    /// What a fresh install starts with: the author's own setup, so nothing has to be configured.
    /// Only what differs from Mac to Mac is left out (VPN profile and Bluetooth device identifiers).
    enum Default {
        static let indicator = IndicatorStyle.none
        static let glass = GlassStyle.regular
        static let transparency = 0.67
        static let topStyle = TopStyle.band
        static let hoverDelay = 0.0
        static let islandEnabled = true
        static let islandOffset = 0.0
        /// VPN app to prefer while no profile is chosen in Settings and none is connected.
        static let vpnProvider = "llc.itdev.incy"
    }

    private enum Key {
        static let all = [indicator, glass, hoverDelay, islandEnabled, islandOffset, vpnServiceID, topStyle, transparency,
                          bluetoothChoices]
        static let indicator = "indicatorStyle"
        static let glass = "glassStyle"
        static let hoverDelay = "hoverDelay"
        static let islandEnabled = "islandEnabled"
        static let islandOffset = "islandOffset"
        static let vpnServiceID = "vpnServiceID"
        static let topStyle = "topStyle"
        static let transparency = "glassTransparency"
        static let indicatorVersion = "indicatorVersion"
        static let bluetoothChoices = "bluetoothChoices"
    }

    @ObservationIgnored private let defaults = UserDefaults.standard

    var indicator: IndicatorStyle {
        didSet { defaults.set(indicator.rawValue, forKey: Key.indicator) }
    }

    var glass: GlassStyle {
        didSet { defaults.set(glass.rawValue, forKey: Key.glass) }
    }

    /// Seconds the pointer must rest on the notch before the panel opens.
    var hoverDelay: Double {
        didSet { defaults.set(hoverDelay, forKey: Key.hoverDelay) }
    }

    /// Virtual "Dynamic Island" on displays without a camera notch.
    var islandEnabled: Bool {
        didSet {
            defaults.set(islandEnabled, forKey: Key.islandEnabled)
            NotificationCenter.default.post(name: .peekLayoutChanged, object: nil)
        }
    }

    /// Horizontal offset of the virtual island from the screen centre, in points.
    var islandOffset: Double {
        didSet {
            defaults.set(islandOffset, forKey: Key.islandOffset)
            NotificationCenter.default.post(name: .peekLayoutChanged, object: nil)
        }
    }

    var vpnServiceID: String? {
        didSet { defaults.set(vpnServiceID, forKey: Key.vpnServiceID) }
    }

    var topStyle: TopStyle {
        didSet { defaults.set(topStyle.rawValue, forKey: Key.topStyle) }
    }

    /// 0 = dense (veiled) glass … 1 = fully clear glass.
    var transparency: Double {
        didSet { defaults.set(transparency, forKey: Key.transparency) }
    }

    /// Bluetooth devices switched on (`true`) or off (`false`) by hand, by address.
    /// Everything else is automatic, see `BluetoothService.panelDevices`.
    var bluetoothChoices: [String: Bool] {
        didSet { defaults.set(bluetoothChoices, forKey: Key.bluetoothChoices) }
    }

    init() {
        // v2 replaced the whole indicator set: start everyone on the new default once.
        if defaults.integer(forKey: Key.indicatorVersion) < 2 {
            defaults.removeObject(forKey: Key.indicator)
            defaults.set(2, forKey: Key.indicatorVersion)
        }
        indicator = Self.stored(Key.indicator, Default.indicator)
        glass = Self.stored(Key.glass, Default.glass)
        hoverDelay = Self.stored(Key.hoverDelay, Default.hoverDelay)
        islandEnabled = Self.stored(Key.islandEnabled, Default.islandEnabled)
        islandOffset = Self.stored(Key.islandOffset, Default.islandOffset)
        vpnServiceID = UserDefaults.standard.string(forKey: Key.vpnServiceID)
        topStyle = Self.stored(Key.topStyle, Default.topStyle)
        transparency = Self.stored(Key.transparency, Default.transparency)
        bluetoothChoices = Self.stored(Key.bluetoothChoices, [:])
    }

    private static func stored<T>(_ key: String, _ fallback: T) -> T {
        UserDefaults.standard.object(forKey: key) as? T ?? fallback
    }

    private static func stored<T: RawRepresentable<String>>(_ key: String, _ fallback: T) -> T {
        T(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? fallback
    }

    // MARK: - Changes made in the Settings window (another process)

    /// Applies changes as they are made there. Costs nothing between them.
    func followSettingsWindow(_ changed: @escaping () -> Void) {
        watch = DefaultsWatch(keys: Key.all) { [weak self] in
            self?.reload()
            changed()
        }
    }

    @ObservationIgnored private var watch: DefaultsWatch?

    /// Assigns only what differs: assigning also saves, and that must not echo back and forth.
    private func reload() {
        func update<T: Equatable>(_ property: ReferenceWritableKeyPath<Settings, T>, _ value: T) {
            if self[keyPath: property] != value { self[keyPath: property] = value }
        }
        update(\.indicator, Self.stored(Key.indicator, Default.indicator))
        update(\.glass, Self.stored(Key.glass, Default.glass))
        update(\.hoverDelay, Self.stored(Key.hoverDelay, Default.hoverDelay))
        update(\.islandEnabled, Self.stored(Key.islandEnabled, Default.islandEnabled))
        update(\.islandOffset, Self.stored(Key.islandOffset, Default.islandOffset))
        update(\.vpnServiceID, UserDefaults.standard.string(forKey: Key.vpnServiceID))
        update(\.topStyle, Self.stored(Key.topStyle, Default.topStyle))
        update(\.transparency, Self.stored(Key.transparency, Default.transparency))
        update(\.bluetoothChoices, Self.stored(Key.bluetoothChoices, [:]))
    }
}

/// Reports changes of keys in the app's defaults, including those made by another process.
final class DefaultsWatch: NSObject {
    private let keys: [String]
    private let changed: () -> Void
    private var isPending = false

    init(keys: [String], changed: @escaping () -> Void) {
        self.keys = keys
        self.changed = changed
        super.init()
        keys.forEach { UserDefaults.standard.addObserver(self, forKeyPath: $0, context: nil) }
    }

    isolated deinit {
        keys.forEach { UserDefaults.standard.removeObserver(self, forKeyPath: $0) }
    }

    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        // Always later, never inside the assignment that caused it; a burst becomes one call.
        DispatchQueue.main.async { [weak self] in self?.report() }
    }

    private func report() {
        guard !isPending else { return }
        isPending = true
        DispatchQueue.main.async { [weak self] in
            self?.isPending = false
            self?.changed()
        }
    }
}
