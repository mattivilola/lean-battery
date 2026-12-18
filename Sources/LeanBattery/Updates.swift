import AppKit
import Sparkle

/// Thin Sparkle 2 wrapper matching the Lean app family pattern.
/// Only active in signed release bundles (`LeanBatteryReleaseBuild = true`).
@MainActor
final class Updates: NSObject {
    static let releasesURL = URL(string: "https://github.com/mattivilola/lean-battery/releases")!

    private(set) var controller: SPUStandardUpdaterController?
    private var started = false

    var isAvailable: Bool { controller != nil }
    var canCheckForUpdates: Bool { controller?.updater.canCheckForUpdates ?? false }

    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyDownloads: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    override init() {
        super.init()
        guard Bundle.main.object(forInfoDictionaryKey: "LeanBatteryReleaseBuild") as? Bool == true else {
            return
        }
        controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    func start() {
        guard let updater = controller?.updater, !started else { return }
        started = true
        do {
            try updater.start()
        } catch {
            NSLog("LeanBattery updater could not start: %@", error.localizedDescription)
        }
    }

    @objc func checkForUpdates(_ sender: Any?) {
        guard isAvailable else {
            NSWorkspace.shared.open(Self.releasesURL)
            return
        }
        start()
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(sender)
    }
}
