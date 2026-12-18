import AppKit
import LeanBatteryCore
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settingsStore = SettingsStore()
    private let updates = Updates()
    private var monitor: PowerMonitor?
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = settingsStore.load()

        let monitor = PowerMonitor(settings: settings) { [weak self] report, switchedToBattery in
            guard let self else { return }
            self.menuBar?.update(report: report)
            if switchedToBattery && self.settingsStore.load().notifyOnBatterySwitch {
                self.postUnplugNotificationIfNeeded(report: report)
            }
        }
        self.monitor = monitor
        self.menuBar = MenuBarController(
            settingsStore: settingsStore,
            monitor: monitor,
            updates: updates,
            settings: settings
        )

        requestNotificationPermissionIfBundled()
        updates.start()
        monitor.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
    }

    private func requestNotificationPermissionIfBundled() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func postUnplugNotificationIfNeeded(report: AnalysisReport) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        var lines: [String] = []
        if let dup = report.duplicateRuntimes {
            lines.append("Duplicate runtimes: \(dup.summary)")
        }
        if !report.watchlistMatches.isEmpty {
            let names = report.watchlistMatches.map(\.appName).joined(separator: ", ")
            lines.append("Heavy apps running: \(names)")
        }
        if !report.staleProcesses.isEmpty {
            lines.append("\(report.staleProcesses.count) stale helper(s) ready to clean")
        }
        if !report.sleepAssertions.isEmpty {
            lines.append("\(report.sleepAssertions.count) app(s) blocking sleep")
        }
        if !report.battery.isLowPowerMode {
            lines.append("Low Power Mode is off")
        }
        if report.isHighBrightness, let b = report.brightness {
            let nits = b.nits.map { " (\($0) nits)" } ?? ""
            lines.append("Brightness is high: \(b.percent)%\(nits)")
        }
        guard !lines.isEmpty else { return }

        let content = UNMutableNotificationContent()
        content.title = "Switched to Battery (\(report.battery.chargePercent)%)"
        content.body = lines.joined(separator: " • ")

        let req = UNNotificationRequest(
            identifier: "com.mattivilola.leanbattery.unplug",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }
}
