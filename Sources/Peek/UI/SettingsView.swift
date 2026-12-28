import AppKit
import SwiftUI
@preconcurrency import Translation

/// Runs the Settings window in its own process (see `SettingsProcess`).
final class SettingsAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = Settings()
    private lazy var vpn = VPNService(settings: settings)
    private lazy var bluetooth = BluetoothService(settings: settings)
    private let translator = TranslatorService()
    private var window: NSWindow?
    private var quitWhenDownloaded: Tracker?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = .hidden(quitTitle: "Закрыть настройки", quit: #selector(NSWindow.performClose(_:)))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        show(downloadLanguages: SettingsProcess.shouldDownload)
        SettingsProcess.onShowAgain { [weak self] in self?.show(downloadLanguages: $0) }
    }

    func applicationWillTerminate(_ notification: Notification) { translator.shutdown() }

    private func show(downloadLanguages: Bool) {
        quitWhenDownloaded = nil
        let window = self.window ?? makeWindow()
        self.window = window
        bluetooth.settingsShown() // not left to windowDidBecomeKey: activation may be refused
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        if downloadLanguages { translator.startDownload() }
    }

    private func makeWindow() -> NSWindow {
        let view = SettingsView()
            .environment(settings)
            .environment(vpn)
            .environment(bluetooth)
            .environment(translator)
        // Fixed-size window. Content-driven window sizing (preferredContentSize) re-enters
        // layout on macOS 26 when the window's corner safe-area insets change and AppKit
        // aborts with an "Update Constraints" loop exception — so the size never follows content.
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: SettingsView.size),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentViewController = controller
        window.setContentSize(SettingsView.size)
        window.title = "Peek"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    /// Back from another app: a device may have been paired in System Settings meanwhile.
    func windowDidBecomeKey(_ notification: Notification) {
        bluetooth.settingsShown()
    }

    /// The process goes away with the window, unless it still has a language download to watch.
    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window = nil
        quitWhenDownloaded = Tracker { [weak self] in
            if self?.translator.isDownloading == false { NSApp.terminate(nil) }
        }
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 500, height: 700)

    @Environment(Settings.self) private var settings
    @Environment(VPNService.self) private var vpn
    @Environment(BluetoothService.self) private var bluetooth
    @Environment(TranslatorService.self) private var translator

    @State private var launchAtLogin = LaunchAgent.isInstalled

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(IndicatorStyle.allCases) { style in
                        IndicatorTile(style: style, selected: settings.indicator == style, state: vpn.state) {
                            withAnimation(.spring(duration: 0.3, bounce: 0.2)) { settings.indicator = style }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Индикатор VPN у чёлки")
            } footer: {
                Text("Зелёный — VPN включён, серый — выключен. Меняется сразу, можно примерить прямо на чёлке.")
            }

            Section("Панель") {
                Picker("Материал", selection: $settings.glass) {
                    ForEach(GlassStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Прозрачность") {
                    HStack(spacing: 8) {
                        Image(systemName: "circle.fill").font(.system(size: 9)).foregroundStyle(.secondary)
                        Slider(value: $settings.transparency, in: 0...1)
                            .frame(width: 170)
                        Image(systemName: "circle").font(.system(size: 9)).foregroundStyle(.secondary)
                        Text("\(Int((settings.transparency * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                }
                Picker("Верх у чёлки", selection: $settings.topStyle) {
                    ForEach(TopStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Задержка открытия") {
                    HStack {
                        Slider(value: $settings.hoverDelay, in: 0...0.5, step: 0.05)
                            .frame(width: 160)
                        Text("\(Int(settings.hoverDelay * 1000)) мс")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 52, alignment: .trailing)
                    }
                }
            }

            Section {
                Toggle("Динамический остров", isOn: $settings.islandEnabled)
                LabeledContent("Смещение") {
                    HStack {
                        Slider(value: $settings.islandOffset, in: -600...600, step: 10)
                            .frame(width: 160)
                        Button("По центру") { settings.islandOffset = 0 }
                            .disabled(settings.islandOffset == 0)
                    }
                }
                .disabled(!settings.islandEnabled)
            } header: {
                Text("Мониторы без чёлки")
            } footer: {
                Text("На внешних мониторах и с закрытой крышкой появится аккуратный остров сверху.")
            }

            Section("VPN") {
                if vpn.services.isEmpty {
                    Text("VPN-профили не найдены").foregroundStyle(.secondary)
                } else {
                    Picker("Профиль", selection: Binding(
                        get: { vpn.current },
                        set: { if let service = $0 { vpn.select(service) } }
                    )) {
                        ForEach(vpn.services) { Text($0.displayName).tag(Optional($0)) }
                    }
                }
            }

            Section {
                bluetoothDevices
                HStack {
                    Button("Подключить новое…", action: bluetooth.openPairing)
                    Spacer()
                    if !settings.bluetoothChoices.isEmpty {
                        Button("Вернуть автоматический выбор") { settings.bluetoothChoices = [:] }
                    }
                }
            } header: {
                Text("Bluetooth в панели")
            } footer: {
                Text("Сами появляются до пяти наушников, которыми ты пользовался последними. Включи здесь колонку или другое устройство, чтобы добавить его, или выключи лишнее.")
            }

            Section("Переводчик") {
                LabeledContent {
                    if translator.languagesReady {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: Palette.green))
                    } else if translator.isDownloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Скачать", action: translator.startDownload)
                    }
                } label: {
                    Text(translator.languagesReady ? "Русский и английский скачаны"
                         : translator.isDownloading ? "Скачивается… окно можно закрыть" : "Языки не скачаны")
                    Text("Перевод работает офлайн, прямо на Mac")
                }
            }

            Section {
                Toggle("Запускать при входе и перезапускать при сбое", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        if enabled { LaunchAgent.install() } else { LaunchAgent.uninstall(stopRunning: false) }
                    }
                HStack {
                    Text("Peek \(Self.version)").foregroundStyle(.secondary)
                    Spacer()
                    Button("Выйти из Peek", action: SettingsProcess.quitPeek)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.size.width, height: Self.size.height)
        .translationTask(translator.downloadRequest) { session in
            await translator.prepareDownload(using: session)
        }
        .task { await translator.checkLanguages() }
    }

    private static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    @ViewBuilder private var bluetoothDevices: some View {
        let shown = Set(bluetooth.devices.map(\.id))
        switch bluetooth.access {
        case .denied:
            LabeledContent("Нет доступа к Bluetooth") {
                Button("Разрешить", action: bluetooth.openSystemSettings)
            }
        case .poweredOff:
            Text("Bluetooth выключен").foregroundStyle(.secondary)
        case .unknown where bluetooth.paired.isEmpty:
            Text("Жду разрешения на Bluetooth…").foregroundStyle(.secondary)
        default:
            if bluetooth.paired.isEmpty {
                Text("Сопряжённых устройств нет").foregroundStyle(.secondary)
            }
            ForEach(bluetooth.paired) { device in
                Toggle(isOn: Binding(get: { shown.contains(device.id) },
                                     set: { bluetooth.setShown($0, device) })) {
                    Label {
                        Text(device.name)
                        if device.isConnected { Text("Подключено") }
                    } icon: {
                        Image(systemName: device.symbol).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Live preview tile for an indicator style.
private struct IndicatorTile: View {
    let style: IndicatorStyle
    let selected: Bool
    let state: VPNService.State
    let action: () -> Void

    private let geometry = IslandGeometry(hasNotch: true, notch: CGSize(width: 64, height: 18), topInset: 0)

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                LinearGradient(colors: [Color(red: 0.24, green: 0.27, blue: 0.4), Color(red: 0.42, green: 0.32, blue: 0.45)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 50)
                    .overlay(alignment: .top) { preview } // overlay: never changes the tile's layout size
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: selected ? 2 : 0.5)
                )
                Text(style.title)
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96))
        .focusEffectDisabled()
    }

    /// Same geometry and layering as the real notch.
    private var preview: some View {
        IndicatorPreview(look: .init(geometry: geometry, style: style, state: state == .unavailable ? .connected : state))
            .allowsHitTesting(false)
    }
}

private struct IndicatorPreview: NSViewRepresentable {
    let look: IndicatorView.Look

    func makeNSView(context: Context) -> ClosedIsland { ClosedIsland() }
    func updateNSView(_ view: ClosedIsland, context: Context) { view.look = look }

    /// A still picture of the closed island: the black shape with its indicator.
    final class ClosedIsland: LayerView {
        private let indicator = IndicatorView(frame: .zero)
        private let island = LayerView(frame: .zero)
        private let shape = CAShapeLayer()
        var look: IndicatorView.Look? { didSet { if look != oldValue { needsLayout = true } } }

        init() {
            super.init(frame: .zero)
            shape.fillColor = Palette.black
            island.layer?.addSublayer(shape)
        }

        override func layout() {
            super.layout()
            guard let look else { return }
            let (geometry, ear) = (look.geometry, look.style.usesEar)
            [indicator, island].forEach { $0.frame = bounds }
            addSubview(island)
            addSubview(indicator, positioned: look.style.drawsBelowIsland ? .below : .above, relativeTo: island)
            let size = geometry.collapsedSize(ear: ear, peeking: false)
            let body = CGRect(x: bounds.midX - size.width / 2 + geometry.collapsedOffset(ear: ear), y: 0, width: size.width, height: size.height)
            Motion.instantly { shape.path = geometry.collapsedShape(peeking: false).path(in: body) }
            indicator.show(look, top: CGPoint(x: bounds.midX, y: 0))
        }
    }
}

private struct PressableStyle: ButtonStyle {
    let scale: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(duration: 0.22, bounce: 0.3), value: configuration.isPressed)
    }
}
