import AppKit

/// Shared services. One instance for the whole app, shared by every screen's island.
final class AppEnvironment {
    let settings = Settings()
    let vpn: VPNService
    let bluetooth: BluetoothService
    let nowPlaying = NowPlayingService()
    let translator = TranslatorService()

    private var reliefTask: Task<Void, Never>?

    init() {
        vpn = VPNService(settings: settings)
        bluetooth = BluetoothService(settings: settings)
        bluetooth.startTracking()
        settings.followSettingsWindow { [vpn, settings] in
            if let chosen = settings.vpnServiceID, chosen != vpn.current?.id { vpn.reload() }
        }
        translator.followSettingsWindow()
        returnFreeMemory(after: 3) // launch and the first drawing of the panel are over by then
    }

    /// Hands freed-but-dirty malloc pages back to the system.
    private func returnFreeMemory(after seconds: Double) {
        reliefTask?.cancel()
        reliefTask = Task {
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// Called once the opening animation is on its way.
    func panelDidOpen() {
        reliefTask?.cancel()
        nowPlaying.activate()
        bluetooth.activate()
        vpn.refreshStatus()
        translator.activate()
    }

    func panelDidClose() {
        nowPlaying.deactivate()
        bluetooth.deactivate()
        translator.deactivate()
        returnFreeMemory(after: 10) // the music stream's grace period is over by then
    }

    func showSettings(downloadLanguages: Bool = false) {
        SettingsProcess.show(downloadLanguages: downloadLanguages)
    }

    func systemDidWake() {
        vpn.reload()
    }

    func shutdown() {
        nowPlaying.stopStream()
        translator.shutdown()
        SettingsProcess.running?.terminate() // a Settings window has nothing to talk to without Peek
    }
}
