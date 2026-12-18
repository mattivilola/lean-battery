import AppKit
import LeanBatteryCore
import ServiceManagement
import UserNotifications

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
    private var lastSavedNote: (text: String, expiresAt: Date)?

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
        } else if report?.isThermalElevated == true {
            symbolName = "thermometer.high"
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
            switch settings.menuBarDisplayMode {
            case .iconOnly:
                break
            case .watts:
                if let w = battery.displayWatts {
                    parts.append(String(format: "%.0fW", w))
                }
            case .percent:
                parts.append("\(battery.chargePercent)%")
            case .both:
                if let w = battery.displayWatts {
                    parts.append("\(battery.chargePercent)% · \(String(format: "%.0fW", w))")
                } else {
                    parts.append("\(battery.chargePercent)%")
                }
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
        let freshBattery = BatteryReader.read()
        let freshThermal = SystemSignals.currentThermalLevel()
        let freshBrightness = settings.warnHighBrightness ? SystemSignals.readBrightness() : nil
        let isHighBrightness: Bool
        if settings.warnHighBrightness, let b = freshBrightness {
            isHighBrightness = b.percent >= settings.highBrightnessPercentThreshold
                || (b.nits ?? 0) >= settings.highBrightnessNitsThreshold
        } else {
            isHighBrightness = false
        }
        let isThermalElevated = settings.warnThermalPressure && freshThermal.isElevated

        let activeReport: AnalysisReport
        if let existing = report {
            activeReport = AnalysisReport(
                timestamp: existing.timestamp,
                battery: freshBattery,
                heavyAlerts: existing.heavyAlerts,
                staleProcesses: existing.staleProcesses,
                watchlistMatches: existing.watchlistMatches,
                topProcesses: existing.topProcesses,
                sleepAssertions: existing.sleepAssertions,
                duplicateRuntimes: existing.duplicateRuntimes,
                brightness: freshBrightness ?? existing.brightness,
                isHighBrightness: isHighBrightness,
                thermalLevel: freshThermal,
                isThermalElevated: isThermalElevated
            )
        } else {
            activeReport = AnalysisReport(
                timestamp: freshBattery.timestamp,
                battery: freshBattery,
                heavyAlerts: [],
                staleProcesses: [],
                watchlistMatches: [],
                topProcesses: [],
                brightness: freshBrightness,
                isHighBrightness: isHighBrightness,
                thermalLevel: freshThermal,
                isThermalElevated: isThermalElevated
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

        if let note = lastSavedNote, note.expiresAt > Date() {
            addInfo(note.text)
        } else {
            lastSavedNote = nil
        }

        // Quick-action nudges (Low Power Mode, high brightness, thermal pressure)
        if b.source == .battery && !b.isLowPowerMode {
            let item = makeActionItem("Enable Low Power Mode…", action: #selector(openBatterySettings))
            item.image = NSImage(systemSymbolName: "leaf", accessibilityDescription: nil)
            menu.addItem(item)
        }

        if b.source == .battery && report.isHighBrightness, let bright = report.brightness {
            let nits = bright.nits.map { " · \($0) nits" } ?? ""
            let item = makeActionItem("High brightness (\(bright.percent)%\(nits)) — Displays…", action: #selector(openDisplaysSettings))
            item.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: nil)
            menu.addItem(item)
        }

        if report.isThermalElevated {
            addInfo("Thermal pressure: \(report.thermalLevel.rawValue)")
        }

        // One-click Save Battery Now
        if report.canQuickSaveBattery {
            menu.addItem(.separator())
            var parts: [String] = []
            if !report.watchlistMatches.isEmpty {
                parts.append("quit \(report.watchlistMatches.count) app(s)")
            }
            if !report.staleProcesses.isEmpty {
                parts.append("clean \(report.staleProcesses.count) stale")
            }
            let saveItem = makeActionItem(
                "Save Battery Now (\(parts.joined(separator: ", ")))",
                action: #selector(saveBatteryNow(_:))
            )
            saveItem.representedObject = report
            saveItem.image = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: nil)
            menu.addItem(saveItem)
        }

        menu.addItem(.separator())

        // Section: Duplicate container runtimes
        if let dup = report.duplicateRuntimes {
            addSectionTitle("DUPLICATE CONTAINER RUNTIMES")
            addInfo("\(dup.summary) are both running")
            for rt in dup.runtimes {
                let quit = makeActionItem(
                    "Quit \(rt.appName) (\(Formatting.cpu(rt.totalCPUPercent)), \(Formatting.memory(bytes: rt.totalResidentBytes)))",
                    action: #selector(quitWatchlistApp(_:))
                )
                quit.representedObject = rt
                menu.addItem(quit)
            }
            let snooze = makeActionItem("Snooze warning 1 hour", action: #selector(snoozeItem(_:)))
            snooze.representedObject = "duplicate-runtimes"
            menu.addItem(snooze)
            menu.addItem(.separator())
        }

        // Section: Sleep blockers
        if !report.sleepAssertions.isEmpty {
            addSectionTitle("PREVENTING SLEEP")
            for assertion in report.sleepAssertions {
                let shortReason = assertion.reason.count > 42
                    ? String(assertion.reason.prefix(40)) + "…"
                    : assertion.reason
                let item = NSMenuItem(
                    title: "\(assertion.processName) — \(shortReason)",
                    action: nil,
                    keyEquivalent: ""
                )
                let sub = NSMenu()
                sub.autoenablesItems = false
                sub.addItem(disabledInfo("PID \(assertion.pid)  •  \(assertion.assertionType)"))
                sub.addItem(.separator())

                let quit = makeActionItem("Quit \(assertion.processName)", action: #selector(quitAssertionApp(_:)))
                quit.representedObject = assertion
                sub.addItem(quit)

                let snooze = makeActionItem("Snooze 1 hour", action: #selector(snoozeItem(_:)))
                snooze.representedObject = assertion.processName
                sub.addItem(snooze)

                let ignore = makeActionItem("Always ignore \(assertion.processName)", action: #selector(ignoreItem(_:)))
                ignore.representedObject = assertion.processName
                sub.addItem(ignore)

                item.submenu = sub
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Section: Watchlist apps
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

        // Section: Sustained high-CPU processes
        if !report.heavyAlerts.isEmpty {
            addSectionTitle("SUSTAINED HIGH CPU")
            for alert in report.heavyAlerts {
                let s = alert.sample
                let title = "\(s.displayName)  (\(Formatting.cpu(s.cpuPercent)), \(Formatting.memory(bytes: s.residentBytes)))"
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.submenu = buildProcessSubmenu(sample: s, extraInfo: "\(alert.consecutiveSamples) samples")
                menu.addItem(item)
            }
            menu.addItem(.separator())
        }

        // Section: Stale background helpers (AI tools, dev servers, custom rules)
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
                let groupItem = NSMenuItem(
                    title: "  • \(group.items.count)× \(group.reason.label) (up to \(oldest))",
                    action: nil,
                    keyEquivalent: ""
                )
                let sub = NSMenu()
                sub.autoenablesItems = false
                let cleanGroup = makeActionItem("Clean these \(group.items.count)", action: #selector(cleanAllStale(_:)))
                cleanGroup.representedObject = group.items
                sub.addItem(cleanGroup)
                sub.addItem(.separator())
                for sp in group.items.prefix(10) {
                    sub.addItem(disabledInfo("PID \(sp.sample.pid)  •  \(Formatting.age(seconds: sp.ageSeconds))  •  \(Formatting.memory(bytes: sp.sample.residentBytes))"))
                }
                groupItem.submenu = sub
                menu.addItem(groupItem)
            }
            menu.addItem(.separator())
        }

        // Clean status
        if report.totalAlertCount == 0 && b.source == .battery {
            addInfo("All clear — no runaway or stale processes")
        }

        // Top CPU processes
        if !report.topProcesses.isEmpty {
            let topItem = NSMenuItem(title: "Top CPU Processes", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.autoenablesItems = false
            for s in report.topProcesses {
                let label = "\(Formatting.cpu(s.cpuPercent).padding(toLength: 6, withPad: " ", startingAt: 0)) \(s.displayName)  (\(Formatting.memory(bytes: s.residentBytes)))"
                let row = NSMenuItem(title: label, action: nil, keyEquivalent: "")
                row.submenu = buildProcessSubmenu(sample: s, extraInfo: nil)
                sub.addItem(row)
            }
            topItem.submenu = sub
            menu.addItem(topItem)
        }

        menu.addItem(.separator())

        // Actions
        menu.addItem(makeActionItem("Scan Now", action: #selector(scanNow), key: "r"))
        menu.addItem(makeActionItem("Open Activity Monitor", action: #selector(openActivityMonitor)))
        menu.addItem(makeActionItem(
            updates.isAvailable ? "Check for Updates…" : "View Releases on GitHub…",
            action: #selector(checkForUpdates(_:))
        ))

        menu.addItem(buildSettingsSubmenu())

        menu.addItem(.separator())
        menu.addItem(makeActionItem("Quit LeanBattery", action: #selector(quitSelf), key: "q"))
    }

    private func buildProcessSubmenu(sample s: ProcessSample, extraInfo: String?) -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        let meta = extraInfo.map { "PID \(s.pid)  •  \($0)  •  \(s.name)" } ?? "PID \(s.pid)  •  \(s.name)"
        sub.addItem(disabledInfo(meta))
        sub.addItem(.separator())

        if let appName = s.appName {
            let quit = makeActionItem("Quit \(appName)", action: #selector(quitSampleApp(_:)))
            quit.representedObject = s
            sub.addItem(quit)

            let alreadyWatched = settings.watchlistApps.contains { $0.caseInsensitiveCompare(appName) == .orderedSame }
            if !alreadyWatched && appName != "LeanBattery" {
                let watch = makeActionItem("Add \(appName) to Watchlist", action: #selector(addToWatchlist(_:)))
                watch.representedObject = appName
                sub.addItem(watch)
            }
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

        return sub
    }

    private func buildSettingsSubmenu() -> NSMenuItem {
        let root = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false

        // Menu bar display mode
        let displayItem = NSMenuItem(title: "Menu Bar Display", action: nil, keyEquivalent: "")
        let displaySub = NSMenu()
        displaySub.autoenablesItems = false
        for mode in MenuBarDisplayMode.allCases {
            let opt = makeActionItem(mode.label, action: #selector(setDisplayMode(_:)))
            opt.representedObject = mode.rawValue
            opt.state = settings.menuBarDisplayMode == mode ? .on : .off
            displaySub.addItem(opt)
        }
        displayItem.submenu = displaySub
        sub.addItem(displayItem)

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

        // Watchlist submenu
        let watchItem = NSMenuItem(title: "Watchlist (\(settings.watchlistApps.count))", action: nil, keyEquivalent: "")
        let watchSub = NSMenu()
        watchSub.autoenablesItems = false
        if settings.watchlistApps.isEmpty {
            watchSub.addItem(disabledInfo("Empty — add apps via Top CPU Processes"))
        } else {
            for app in settings.watchlistApps {
                let row = makeActionItem("Remove \(app)", action: #selector(removeFromWatchlist(_:)))
                row.representedObject = app
                watchSub.addItem(row)
            }
        }
        watchItem.submenu = watchSub
        sub.addItem(watchItem)

        sub.addItem(.separator())

        // Detection toggles
        sub.addItem(makeToggle("Detect Stale AI Tool Helpers", on: settings.enableAIToolStaleRules, action: #selector(toggleAIToolRules)))
        sub.addItem(makeToggle("Detect Idle Dev Servers (2h+)", on: settings.enableDevServerStaleRules, action: #selector(toggleDevServerRules)))
        sub.addItem(makeToggle("Warn on Duplicate Container Runtimes", on: settings.warnDuplicateRuntimes, action: #selector(toggleDuplicateRuntimes)))
        sub.addItem(makeToggle("Warn on Sleep-Blocking Apps", on: settings.warnSleepBlockers, action: #selector(toggleSleepBlockers)))
        sub.addItem(makeToggle("Warn on High Brightness (≥350 nits)", on: settings.warnHighBrightness, action: #selector(toggleHighBrightness)))
        sub.addItem(makeToggle("Warn on Thermal Pressure", on: settings.warnThermalPressure, action: #selector(toggleThermalPressure)))
        sub.addItem(makeActionItem("Edit Custom Rules JSON…", action: #selector(openCustomRulesFile)))

        sub.addItem(.separator())

        sub.addItem(makeToggle("Notify on Unplug (if alerts)", on: settings.notifyOnBatterySwitch, action: #selector(toggleNotify)))
        sub.addItem(makeToggle("Launch at Login", on: SMAppService.mainApp.status == .enabled, action: #selector(toggleLaunchAtLogin)))

        if updates.isAvailable {
            sub.addItem(.separator())
            sub.addItem(makeToggle("Check for Updates Automatically", on: updates.automaticallyChecks, action: #selector(toggleAutoCheckUpdates)))
            sub.addItem(makeToggle("Download Updates Automatically", on: updates.automaticallyDownloads, action: #selector(toggleAutoDownloadUpdates)))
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

    private func makeToggle(_ title: String, on: Bool, action: Selector) -> NSMenuItem {
        let item = makeActionItem(title, action: action)
        item.state = on ? .on : .off
        return item
    }

    private func persist(_ mutate: (inout AppSettings) -> Void) {
        mutate(&settings)
        settingsStore.save(settings)
        monitor.updateSettings(settings)
        updateStatusButton()
    }

    private func postInfoNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let req = UNNotificationRequest(
            identifier: "com.mattivilola.leanbattery.saved",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Actions

    @objc private func saveBatteryNow(_ sender: NSMenuItem) {
        guard let report = sender.representedObject as? AnalysisReport else { return }
        let beforeWatts = BatteryReader.read().displayWatts

        var quitCount = 0
        for match in report.watchlistMatches {
            if ProcessActions.quitApp(named: match.appName, representativePID: match.representativePID) {
                quitCount += 1
            }
        }
        let cleanedCount = ProcessActions.terminateStale(report.staleProcesses)

        var parts: [String] = []
        if quitCount > 0 { parts.append("Quit \(quitCount) app(s)") }
        if cleanedCount > 0 { parts.append("cleaned \(cleanedCount) stale helper(s)") }
        let summary = parts.isEmpty ? "Nothing to stop" : parts.joined(separator: ", ")
        lastSavedNote = (summary, Date().addingTimeInterval(120))

        // Quick scan to refresh menu, then measure wattage delta after 12s.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.monitor.scanNow()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
            guard let self else { return }
            self.monitor.scanNow()
            let afterWatts = BatteryReader.read().displayWatts
            let body: String
            if let before = beforeWatts, let after = afterWatts {
                let delta = before - after
                let deltaText = delta > 0.3 ? " (saved ~\(Formatting.watts(delta)))" : ""
                body = "\(summary) · \(Formatting.watts(before)) → \(Formatting.watts(after))\(deltaText)"
            } else {
                body = summary
            }
            self.lastSavedNote = (body, Date().addingTimeInterval(120))
            self.postInfoNotification(title: "LeanBattery Cleanup Done", body: body)
        }
    }

    @objc private func scanNow() {
        monitor.scanNow()
    }

    @objc private func openBatterySettings() {
        ProcessActions.openBatterySettings()
    }

    @objc private func openDisplaysSettings() {
        ProcessActions.openDisplaysSettings()
    }

    @objc private func openActivityMonitor() {
        ProcessActions.openActivityMonitor()
    }

    @objc private func openCustomRulesFile() {
        ProcessActions.openCustomRulesFile()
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

    @objc private func quitAssertionApp(_ sender: NSMenuItem) {
        guard let assertion = sender.representedObject as? SleepAssertion else { return }
        ProcessActions.quitApp(named: assertion.processName, representativePID: assertion.pid)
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

    @objc private func addToWatchlist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            if !s.watchlistApps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                s.watchlistApps.append(name)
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

    @objc private func setDisplayMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = MenuBarDisplayMode(rawValue: raw) else { return }
        persist { $0.menuBarDisplayMode = mode }
    }

    @objc private func setPollInterval(_ sender: NSMenuItem) {
        persist { $0.pollIntervalSeconds = sender.tag }
    }

    @objc private func setCPUThreshold(_ sender: NSMenuItem) {
        persist { $0.cpuThresholdPercent = Double(sender.tag) }
    }

    @objc private func toggleAIToolRules() {
        persist { $0.enableAIToolStaleRules.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleDevServerRules() {
        persist { $0.enableDevServerStaleRules.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleDuplicateRuntimes() {
        persist { $0.warnDuplicateRuntimes.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleSleepBlockers() {
        persist { $0.warnSleepBlockers.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleHighBrightness() {
        persist { $0.warnHighBrightness.toggle() }
        monitor.scanNow()
    }

    @objc private func toggleThermalPressure() {
        persist { $0.warnThermalPressure.toggle() }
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
            // Silently ignore if running outside a registered .app bundle.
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
