import AppKit
import LeanBatteryCore
import ServiceManagement

/// Pure AppKit menu bar UI (`NSStatusItem` + `NSMenu`).
/// Zero SwiftUI, zero animations, zero work when the menu is closed.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    private let settingsStore: SettingsStore
    private let monitor: PowerMonitor
    private let updates: Updates
    private var settings: AppSettings
    private var report: AnalysisReport?

    init(settingsStore: SettingsStore, monitor: PowerMonitor, updates: Updates, settings: AppSettings) {
        self.settingsStore = settingsStore
        self.monitor = monitor
        self.updates = updates
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateStatusButton()
    }

    func update(report: AnalysisReport) {
        self.report = report
        updateStatusButton()
    }

    // MARK: - Status Bar Button

    private func updateStatusButton() {
        guard let button = statusItem.button else { return }

        guard let battery = report?.battery else {
            button.image = NSImage(systemSymbolName: "battery.100percent", accessibilityDescription: "LeanBattery")
            button.image?.isTemplate = true
            button.title = ""
            return
        }

        let symbolName: String
        let alerts = report?.totalAlertCount ?? 0
        if battery.source == .ac {
            symbolName = battery.isCharging ? "battery.100percent.bolt" : "powerplug"
        } else if alerts > 0 {
            symbolName = "bolt.trianglebadge.exclamationmark"
        } else if battery.chargePercent <= 20 {
            symbolName = "battery.25percent"
        } else if battery.chargePercent <= 50 {
            symbolName = "battery.50percent"
        } else if battery.chargePercent <= 80 {
            symbolName = "battery.75percent"
        } else {
            symbolName = "battery.100percent"
        }

        let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: "LeanBattery")
        img?.isTemplate = true
        button.image = img
        button.imagePosition = .imageLeading

        if battery.source == .battery {
            var parts: [String] = []
            if settings.showWattsInMenuBar, let w = battery.displayWatts {
                parts.append(String(format: "%.0fW", w))
            }
            if alerts > 0 {
                parts.append("•\(alerts)")
            }
            button.title = parts.isEmpty ? "" : " " + parts.joined(separator: " ")
        } else {
            button.title = ""
        }

        let sourceLabel = battery.source == .battery ? "Battery" : "AC Power"
        let wattsText = battery.displayWatts.map { " · \(Formatting.watts($0))" } ?? ""
        button.toolTip = "LeanBattery — \(sourceLabel) \(battery.chargePercent)%\(wattsText)"
    }

    // MARK: - NSMenuDelegate (built lazily on click)

    func menuWillOpen(_ menu: NSMenu) {
        // Refresh battery snapshot immediately (<1 ms) so charge & wattage are crisp.
        let freshBattery = BatteryReader.read()
        let activeReport: AnalysisReport
        if let existing = report {
            activeReport = AnalysisReport(
                timestamp: existing.timestamp,
                battery: freshBattery,
                heavyAlerts: existing.heavyAlerts,
                staleProcesses: existing.staleProcesses,
                watchlistMatches: existing.watchlistMatches,
                topProcesses: existing.topProcesses
            )
        } else {
            activeReport = AnalysisReport(
                timestamp: freshBattery.timestamp,
                battery: freshBattery,
                heavyAlerts: [],
                staleProcesses: [],
                watchlistMatches: [],
                topProcesses: []
            )
        }
        rebuildMenu(with: activeReport)
    }

    private func rebuildMenu(with report: AnalysisReport) {
        menu.removeAllItems()
        let b = report.battery

        // Header: Battery summary
        if b.source == .battery {
            let watts = b.displayWatts.map { " · \(Formatting.watts($0))" } ?? ""
            addHeader("Battery \(b.chargePercent)%\(watts)")
            addInfo("Remaining: \(b.formattedTimeRemaining)  •  Low Power: \(b.isLowPowerMode ? "On" : "Off")")
        } else {
            let state = b.isCharging ? "Charging" : "AC Power"
            let watts = b.displayWatts.map { " · \(Formatting.watts($0))" } ?? ""
            addHeader("\(state) \(b.chargePercent)%\(watts)")
            addInfo("Sleeping on AC (0.0% CPU)")
        }

        if let health = b.maxCapacityPercent, let cycles = b.cycleCount {
            addInfo("Health: \(health)%  •  \(cycles) cycles")
        } else if let cycles = b.cycleCount {
            addInfo("Cycles: \(cycles)")
        }

        if b.source == .battery && !b.isLowPowerMode {
            let item = makeActionItem("Enable Low Power Mode…", action: #selector(openBatterySettings))
            item.image = NSImage(systemSymbolName: "leaf", accessibilityDescription: nil)
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // Section 1: Watchlist apps (on battery or after manual scan)
        if !report.watchlistMatches.isEmpty {
            addSectionTitle("HEAVY APPS RUNNING")
            for match in report.watchlistMatches {
                let cpu = Formatting.cpu(match.totalCPUPercent)
                let mem = Formatting.memory(bytes: match.totalResidentBytes)
                let item = NSMenuItem(
                    title: "\(match.appName)  (\(cpu), \(mem))",
                    action: nil,
                    keyEquivalent: ""
                )
                let sub = NSMenu()
                sub.autoenablesItems = false
                let quit = makeActionItem("Quit \(match.appName)", action: #selector(quitWatchlistApp(_:)))
                quit.representedObject = match
                sub.addItem(quit)

                let snooze = makeActionItem("Snooze 1 hour", action: #selector(snoozeItem(_:)))
                snooze.representedObject = match.appName
                sub.addItem(snooze)

                let remove = makeActionItem("Remove from watchlist", action: #selector(removeFromWatchlist(_:)))
                remove.representedObject = match.appName
                sub.addItem(remove)

                item.submenu = sub
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Section 2: Sustained high-CPU processes
        if !report.heavyAlerts.isEmpty {
            addSectionTitle("SUSTAINED HIGH CPU")
            for alert in report.heavyAlerts {
                let s = alert.sample
                let title = "\(s.displayName)  (\(Formatting.cpu(s.cpuPercent)), \(Formatting.memory(bytes: s.residentBytes)))"
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let sub = NSMenu()
                sub.autoenablesItems = false

                sub.addItem(disabledInfo("PID \(s.pid)  •  \(alert.consecutiveSamples) samples  •  \(s.name)"))
                sub.addItem(.separator())

                if let appName = s.appName {
                    let quit = makeActionItem("Quit \(appName)", action: #selector(quitSampleApp(_:)))
                    quit.representedObject = s
                    sub.addItem(quit)
                }

                let term = makeActionItem("Terminate PID \(s.pid) (SIGTERM)", action: #selector(terminateSample(_:)))
                term.representedObject = s
                sub.addItem(term)

                let snooze = makeActionItem("Snooze 1 hour", action: #selector(snoozeItem(_:)))
                snooze.representedObject = s.displayName
                sub.addItem(snooze)

                let ignore = makeActionItem("Always ignore \(s.displayName)", action: #selector(ignoreItem(_:)))
                ignore.representedObject = s.displayName
                sub.addItem(ignore)

                item.submenu = sub
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Section 3: Stale background helpers (Codex/ChatGPT preset)
        if !report.staleProcesses.isEmpty {
            addSectionTitle("STALE HELPERS")
            let mem = String(format: "%.0f MB", report.totalStaleMemoryMB)
            let cleanAll = makeActionItem(
                "Clean \(report.staleProcesses.count) stale helper(s) (\(mem))",
                action: #selector(cleanAllStale(_:))
            )
            cleanAll.representedObject = report.staleProcesses
            cleanAll.image = NSImage(systemSymbolName: "trash", accessibilityDescription: nil)
            menu.addItem(cleanAll)

            for group in report.staleGroups {
                let oldest = group.items.first.map { Formatting.age(seconds: $0.ageSeconds) } ?? ""
                addInfo("  • \(group.items.count)× \(group.reason.rawValue) (up to \(oldest))")
            }
            menu.addItem(.separator())
        }

        // Section 4: Clean status or Top CPU processes
        if report.totalAlertCount == 0 && b.source == .battery {
            addInfo("All clear — no runaway or stale processes")
        }

        if !report.topProcesses.isEmpty {
            let topItem = NSMenuItem(title: "Top CPU Processes", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            for s in report.topProcesses {
                let label = "\(Formatting.cpu(s.cpuPercent).padding(toLength: 6, withPad: " ", startingAt: 0)) \(s.displayName)  (\(Formatting.memory(bytes: s.residentBytes)))"
                let row = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                let rowSub = NSMenu()
                rowSub.autoenablesItems = false
                rowSub.addItem(disabledInfo("PID \(s.pid)  •  \(s.name)"))
                if let appName = s.appName {
                    let quit = makeActionItem("Quit \(appName)", action: #selector(quitSampleApp(_:)))
                    quit.representedObject = s
                    rowSub.addItem(quit)
                }
                let term = makeActionItem("Terminate PID \(s.pid)", action: #selector(terminateSample(_:)))
                term.representedObject = s
                rowSub.addItem(term)
                row.submenu = rowSub
                sub.addItem(row)
            }
            topItem.submenu = sub
            menu.addItem(topItem)
        }

        menu.addItem(.separator())

        // Actions
        let scan = makeActionItem("Scan Now", action: #selector(scanNow), key: "r")
        menu.addItem(scan)

        let am = makeActionItem("Open Activity Monitor", action: #selector(openActivityMonitor))
        menu.addItem(am)

        let checkUpdates = makeActionItem(
            updates.isAvailable ? "Check for Updates…" : "View Releases on GitHub…",
            action: #selector(checkForUpdates(_:))
        )
        menu.addItem(checkUpdates)

        // Settings submenu
        menu.addItem(buildSettingsSubmenu())

        menu.addItem(.separator())
        menu.addItem(makeActionItem("Quit LeanBattery", action: #selector(quitSelf), key: "q"))
    }

    private func buildSettingsSubmenu() -> NSMenuItem {
        let root = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false

        // Poll interval
        let intervalItem = NSMenuItem(title: "Poll Interval (Battery)", action: nil, keyEquivalent: "")
        let intervalSub = NSMenu()
        intervalSub.autoenablesItems = false
        for seconds in [30, 60, 120] {
            let opt = makeActionItem("\(seconds) seconds", action: #selector(setPollInterval(_:)))
            opt.tag = seconds
            opt.state = settings.pollIntervalSeconds == seconds ? .on : .off
            intervalSub.addItem(opt)
        }
        intervalItem.submenu = intervalSub
        sub.addItem(intervalItem)

        // CPU threshold
        let threshItem = NSMenuItem(title: "CPU Alert Threshold", action: nil, keyEquivalent: "")
        let threshSub = NSMenu()
        threshSub.autoenablesItems = false
        for pct in [10, 15, 25, 40] {
            let opt = makeActionItem("≥ \(pct)% CPU", action: #selector(setCPUThreshold(_:)))
            opt.tag = pct
            opt.state = Int(settings.cpuThresholdPercent) == pct ? .on : .off
            threshSub.addItem(opt)
        }
        threshItem.submenu = threshSub
        sub.addItem(threshItem)

        sub.addItem(.separator())

        let watts = makeActionItem("Show Watts in Menu Bar", action: #selector(toggleShowWatts))
        watts.state = settings.showWattsInMenuBar ? .on : .off
        sub.addItem(watts)

        let codex = makeActionItem("Detect Stale Codex Helpers", action: #selector(toggleCodexRules))
        codex.state = settings.enableCodexStaleRules ? .on : .off
        sub.addItem(codex)

        let notify = makeActionItem("Notify on Unplug (if alerts)", action: #selector(toggleNotify))
        notify.state = settings.notifyOnBatterySwitch ? .on : .off
        sub.addItem(notify)

        let login = makeActionItem("Launch at Login", action: #selector(toggleLaunchAtLogin))
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        sub.addItem(login)

        if updates.isAvailable {
            sub.addItem(.separator())
            let autoCheck = makeActionItem("Check for Updates Automatically", action: #selector(toggleAutoCheckUpdates))
            autoCheck.state = updates.automaticallyChecks ? .on : .off
            sub.addItem(autoCheck)

            let autoDownload = makeActionItem("Download Updates Automatically", action: #selector(toggleAutoDownloadUpdates))
            autoDownload.state = updates.automaticallyDownloads ? .on : .off
            sub.addItem(autoDownload)
        }

        if !settings.ignoredNames.filter({ !AppSettings.defaultIgnored.contains($0) }).isEmpty {
            sub.addItem(.separator())
            sub.addItem(makeActionItem("Reset Ignored Processes", action: #selector(resetIgnored)))
        }

        sub.addItem(.separator())
        sub.addItem(makeActionItem("Reset Defaults", action: #selector(resetDefaults)))

        root.submenu = sub
        return root
    }

    // MARK: - Helpers

    private func addHeader(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.boldSystemFont(ofSize: 13)]
        )
        menu.addItem(item)
    }

    private func addSectionTitle(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        menu.addItem(item)
    }

    private func addInfo(_ title: String) {
        menu.addItem(disabledInfo(title))
    }

    private func disabledInfo(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        return item
    }

    private func makeActionItem(_ title: String, action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        return item
    }

    private func persist(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        settingsStore.save(settings)
        monitor.updateSettings(settings)
        updateStatusButton()
    }

    // MARK: - Actions

    @objc private func scanNow() {
        monitor.scanNow()
    }

    @objc private func openBatterySettings() {
        ProcessActions.openBatterySettings()
    }

    @objc private func openActivityMonitor() {
        ProcessActions.openActivityMonitor()
    }

    @objc private func checkForUpdates(_ sender: Any?) {
        updates.checkForUpdates(sender)
    }

    @objc private func toggleAutoCheckUpdates() {
        updates.automaticallyChecks.toggle()
    }

    @objc private func toggleAutoDownloadUpdates() {
        updates.automaticallyDownloads.toggle()
    }

    @objc private func quitWatchlistApp(_ sender: NSMenuItem) {
        guard let match = sender.representedObject as? WatchlistMatch else { return }
        ProcessActions.quitApp(named: match.appName, representativePID: match.representativePID)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.monitor.scanNow()
        }
    }

    @objc private func quitSampleApp(_ sender: NSMenuItem) {
        guard let sample = sender.representedObject as? ProcessSample,
              let appName = sample.appName else { return }
        ProcessActions.quitApp(named: appName, representativePID: sample.pid)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.monitor.scanNow()
        }
    }

    @objc private func terminateSample(_ sender: NSMenuItem) {
        guard let sample = sender.representedObject as? ProcessSample else { return }
        ProcessActions.terminateSafely(sample: sample)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.monitor.scanNow()
        }
    }

    @objc private func cleanAllStale(_ sender: NSMenuItem) {
        guard let items = sender.representedObject as? [StaleProcess] else { return }
        ProcessActions.terminateStale(items)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.monitor.scanNow()
        }
    }

    @objc private func snoozeItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        monitor.snooze(name: name, duration: 3600)
    }

    @objc private func ignoreItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            if !s.ignoredNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                s.ignoredNames.append(name)
            }
        }
        monitor.scanNow()
    }

    @objc private func removeFromWatchlist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            s.watchlistApps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        monitor.scanNow()
    }

    @objc private func setPollInterval(_ sender: NSMenuItem) {
        persist { $0.pollIntervalSeconds = sender.tag }
    }

    @objc private func setCPUThreshold(_ sender: NSMenuItem) {
        persist { $0.cpuThresholdPercent = Double(sender.tag) }
    }

    @objc private func toggleShowWatts() {
        persist { $0.showWattsInMenuBar.toggle() }
    }

    @objc private func toggleCodexRules() {
        persist { $0.enableCodexStaleRules.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleNotify() {
        persist { $0.notifyOnBatterySwitch.toggle() }
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            // Silently ignore if running outside a signed/registered .app bundle.
        }
    }

    @objc private func resetIgnored() {
        persist { $0.ignoredNames = AppSettings.defaultIgnored }
        monitor.scanNow()
    }

    @objc private func resetDefaults() {
        persist { $0 = .default }
        monitor.scanNow()
    }

    @objc private func quitSelf() {
        NSApplication.shared.terminate(nil)
    }
}
