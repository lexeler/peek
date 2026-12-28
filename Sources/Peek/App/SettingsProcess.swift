import AppKit

/// The Settings window runs as `Peek --settings`, a second copy of the app that lives only as long as
/// the window. Changes reach the island through the shared defaults (see `Settings.followSettingsWindow`).
enum SettingsProcess {
    static let flag = "--settings"
    private static let downloadFlag = "--download-languages"
    private static let showAgain = Notification.Name("com.lexeler.Peek.settings.show")

    /// The process of an open Settings window. `InstanceGuard` allows only one Peek besides it.
    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "com.lexeler.Peek")
            .first { $0.processIdentifier != getpid() && !$0.isTerminated }
    }

    static func show(downloadLanguages: Bool) {
        if let running {
            DistributedNotificationCenter.default().postNotificationName(
                showAgain, object: downloadLanguages ? downloadFlag : nil, userInfo: nil, deliverImmediately: true)
            running.activate()
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.addsToRecentItems = false
        // Started by launchd or not: the login switch in Settings has to know (see `LaunchAgent.install`).
        configuration.arguments = [flag] + (downloadLanguages ? [downloadFlag] : [])
            + (LaunchAgent.launchedByAgent ? [LaunchAgent.agentFlag] : [])
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration)
    }

    static var shouldDownload: Bool { CommandLine.arguments.contains(downloadFlag) }

    /// Reports (inside the Settings process) that the window was asked for again.
    static func onShowAgain(_ handler: @escaping @MainActor (_ downloadLanguages: Bool) -> Void) {
        DistributedNotificationCenter.default().addObserver(forName: showAgain, object: nil, queue: .main) { note in
            let object = note.object as? String
            MainActor.assumeIsolated { handler(object == downloadFlag) }
        }
    }

    /// Quits Peek itself, from the Settings process.
    static func quitPeek() {
        running?.terminate()
        NSApp.terminate(nil)
    }
}
