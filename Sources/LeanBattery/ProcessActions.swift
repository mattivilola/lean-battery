import AppKit
import Darwin
import LeanBatteryCore

@MainActor
enum ProcessActions {
    /// Gracefully quits a GUI app via `NSRunningApplication.terminate()` (same as Cmd+Q).
    @discardableResult
    static func quitApp(named appName: String, representativePID: pid_t) -> Bool {
        if let app = NSRunningApplication(processIdentifier: representativePID), app.terminate() {
            return true
        }

        let lower = appName.lowercased()
        let aliases: Set<String>
        if lower == "docker desktop" || lower == "docker" {
            aliases = ["docker desktop", "docker"]
        } else {
            aliases = [lower]
        }

        var didTerminate = false
        for app in NSWorkspace.shared.runningApplications {
            let localized = app.localizedName?.lowercased() ?? ""
            let bundle = app.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
            if aliases.contains(localized) || aliases.contains(bundle) {
                if app.terminate() {
                    didTerminate = true
                }
            }
        }
        return didTerminate
    }

    /// Sends SIGTERM to a single process after verifying its start timestamp (prevents PID reuse accidents).
    @discardableResult
    static func terminateSafely(sample: ProcessSample) -> Bool {
        guard let currentStart = ProcessSampler.startTime(for: sample.pid),
              currentStart == sample.startTime
        else {
            return false
        }
        return kill(sample.pid, SIGTERM) == 0
    }

    /// Sends SIGTERM to multiple stale processes safely, returning how many were signaled.
    @discardableResult
    static func terminateStale(_ items: [StaleProcess]) -> Int {
        var count = 0
        for item in items {
            if terminateSafely(sample: item.sample) {
                count += 1
            }
        }
        return count
    }

    static func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openDisplaysSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openActivityMonitor() {
        let url = URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        NSWorkspace.shared.open(url)
    }

    static func openCustomRulesFile() {
        do {
            let url = try CustomRulesLoader.ensureTemplateExists()
            NSWorkspace.shared.open(url)
        } catch {
            NSLog("LeanBattery could not create custom rules template: %@", error.localizedDescription)
        }
    }
}
