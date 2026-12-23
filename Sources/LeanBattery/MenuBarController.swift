import AppKit
import LeanBatteryCore
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications

/// Pure AppKit menu bar controller backed by a transient `NSPopover`.
/// When closed, `contentViewController` is released so idle CPU is 0.0% and zero layers remain.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate, PopoverActionDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()

    private let settingsStore: SettingsStore
    private let monitor: PowerMonitor
    private let updates: Updates
    private var settings: AppSettings
    private var report: AnalysisReport?
    private var activeFeedback: (feedback: ActionFeedback, expiresAt: Date?)?
    private var feedbackDismissWorkItem: DispatchWorkItem?
    private var isManualScanInFlight = false

    init(settingsStore: SettingsStore, monitor: PowerMonitor, updates: Updates, settings: AppSettings) {
        self.settingsStore = settingsStore
        self.monitor = monitor
        self.updates = updates
        self.settings = settings
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        popover.behavior = .transient
        popover.animates = false
        popover.appearance = NSAppearance(named: .darkAqua)
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateStatusButton()
    }

    func update(report: AnalysisReport) {
        self.report = report
        updateStatusButton()

        if isManualScanInFlight {
            isManualScanInFlight = false
            let alerts = report.totalAlertCount
            let summary = alerts == 0
                ? "Scan complete · All clear"
                : "Scan complete · \(alerts) alert\(alerts == 1 ? "" : "s")"
            storeFeedback(ActionFeedback(kind: .success, message: summary), autoClearAfter: 5)
        }

        if popover.isShown, let vc = popover.contentViewController as? PopoverViewController {
            vc.update(report: report, settings: settings, feedback: currentFeedback())
            popover.contentSize = vc.preferredContentSize
        }
    }

    private func currentFeedback() -> ActionFeedback? {
        guard let entry = activeFeedback else { return nil }
        if let exp = entry.expiresAt, exp <= Date() {
            activeFeedback = nil
            return nil
        }
        return entry.feedback
    }

    private func storeFeedback(_ feedback: ActionFeedback, autoClearAfter seconds: TimeInterval?) {
        feedbackDismissWorkItem?.cancel()
        feedbackDismissWorkItem = nil

        let expiresAt = seconds.map { Date().addingTimeInterval($0) }
        activeFeedback = (feedback, expiresAt)

        if let seconds, popover.isShown {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                if self.activeFeedback?.feedback == feedback {
                    self.activeFeedback = nil
                    if self.popover.isShown, let vc = self.popover.contentViewController as? PopoverViewController {
                        vc.updateFeedbackOnly(nil)
                        self.popover.contentSize = vc.preferredContentSize
                    }
                }
            }
            feedbackDismissWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        }
    }

    private func showFeedback(_ feedback: ActionFeedback, autoClearAfter seconds: TimeInterval? = 8, fullReload: Bool = false) {
        storeFeedback(feedback, autoClearAfter: seconds)
        if popover.isShown, let vc = popover.contentViewController as? PopoverViewController {
            if fullReload {
                vc.update(report: buildFreshReport(), settings: settings, feedback: feedback)
            } else {
                vc.updateFeedbackOnly(feedback)
            }
            popover.contentSize = vc.preferredContentSize
        }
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

    // MARK: - Popover Lifecycle

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }

        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            if popover.isShown { popover.performClose(sender) }
            let menu = buildSettingsMenu()
            menu.addItem(.separator())
            menu.addItem(makeActionItem("Quit LeanBattery", action: #selector(quitSelf), key: "q"))
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
            return
        }

        if popover.isShown {
            popover.performClose(sender)
            return
        }

        let freshReport = buildFreshReport()
        let vc = PopoverViewController(
            report: freshReport,
            settings: settings,
            updatesAvailable: updates.isAvailable,
            feedback: currentFeedback(),
            delegate: self
        )
        popover.contentViewController = vc
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentSize = vc.preferredContentSize
        NSApp.activate(ignoringOtherApps: true)
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the entire view hierarchy and cancel any UI dismiss timers so 0 layers & 0 timers stay alive when closed.
        feedbackDismissWorkItem?.cancel()
        feedbackDismissWorkItem = nil
        popover.contentViewController = nil
    }

    private func buildFreshReport() -> AnalysisReport {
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

        if let existing = report {
            return AnalysisReport(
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
        }
        return AnalysisReport(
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

    // MARK: - PopoverActionDelegate

    func popoverDidRequestSaveBattery(_ report: AnalysisReport) {
        let beforeWatts = BatteryReader.read().displayWatts
        showFeedback(ActionFeedback(kind: .working, message: "Saving battery…"), autoClearAfter: nil)

        var quitCount = 0
        for match in report.watchlistMatches {
            if ProcessActions.quitApp(named: match.appName, representativePID: match.representativePID) {
                quitCount += 1
            }
        }

        let staleItems = report.staleProcesses
        Task { @MainActor [weak self] in
            guard let self else { return }
            let cleanResult = await ProcessActions.terminateStaleVerified(staleItems)

            var parts: [String] = []
            if quitCount > 0 {
                parts.append("Quit \(quitCount) app\(quitCount == 1 ? "" : "s")")
            }
            if cleanResult.terminated > 0 {
                let mem = Formatting.memory(bytes: cleanResult.freedBytes)
                parts.append("cleaned \(cleanResult.terminated) stale (~\(mem))")
            } else if cleanResult.alreadyGone > 0 {
                parts.append("\(cleanResult.alreadyGone) already exited")
            }
            if cleanResult.failed > 0 {
                parts.append("\(cleanResult.failed) couldn't stop")
            }

            let summary = parts.isEmpty ? "Nothing to stop" : parts.joined(separator: ", ")
            let kind: ActionFeedbackKind = (cleanResult.failed > 0 && quitCount == 0 && cleanResult.terminated == 0)
                ? .warning
                : (parts.isEmpty ? .warning : .success)
            self.showFeedback(ActionFeedback(kind: kind, message: summary), autoClearAfter: 60)
            self.monitor.scanNow()

            if quitCount > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                    self?.monitor.scanNow()
                }
            }

            DispatchQueue.main.asyncAfter(deadline: .now() + 10.0) { [weak self] in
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
                self.showFeedback(ActionFeedback(kind: kind, message: body), autoClearAfter: 60)
                self.postInfoNotification(title: "LeanBattery Cleanup Done", body: body)
            }
        }
    }

    func popoverDidRequestScan() {
        isManualScanInFlight = true
        showFeedback(ActionFeedback(kind: .working, message: "Scanning processes…"), autoClearAfter: nil)
        monitor.scanNow()
    }

    func popoverDidRequestOpenBatterySettings() {
        popover.performClose(nil)
        ProcessActions.openBatterySettings()
    }

    func popoverDidRequestOpenDisplaysSettings() {
        popover.performClose(nil)
        ProcessActions.openDisplaysSettings()
    }

    func popoverDidRequestOpenActivityMonitor() {
        popover.performClose(nil)
        ProcessActions.openActivityMonitor()
    }

    func popoverDidRequestCheckForUpdates() {
        popover.performClose(nil)
        updates.checkForUpdates(nil)
    }

    func popoverDidRequestShowSettingsMenu(from view: NSView) {
        let menu = buildSettingsMenu()
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    func popoverDidRequestQuitSelf() {
        NSApplication.shared.terminate(nil)
    }

    func popoverDidRequestQuitApp(name: String, pid: pid_t) {
        showFeedback(ActionFeedback(kind: .working, message: "Quitting \(name)…"), autoClearAfter: nil)
        let outcome = ProcessActions.quitAppWithOutcome(named: name, representativePID: pid)

        switch outcome {
        case .sentQuit:
            showFeedback(ActionFeedback(kind: .success, message: "Sent Quit to \(name)"), autoClearAfter: 8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.monitor.scanNow()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.monitor.scanNow()
            }
        case .terminated:
            showFeedback(ActionFeedback(kind: .success, message: "Stopped \(name) (PID \(pid))"), autoClearAfter: 8)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.monitor.scanNow()
            }
        case .systemProtected:
            showFeedback(
                ActionFeedback(kind: .warning, message: "\(name) is a system process — use Snooze or Ignore"),
                autoClearAfter: 10,
                fullReload: true
            )
        case .notFound:
            showFeedback(ActionFeedback(kind: .success, message: "\(name) is no longer running"), autoClearAfter: 6)
            monitor.scanNow()
        case .failed:
            showFeedback(
                ActionFeedback(kind: .warning, message: "Couldn't quit \(name) — try Activity Monitor or Ignore"),
                autoClearAfter: 10,
                fullReload: true
            )
        }
    }

    func popoverDidRequestCleanStale(_ items: [StaleProcess]) {
        let count = items.count
        let noun = count == 1 ? "stale helper" : "stale helpers"
        showFeedback(ActionFeedback(kind: .working, message: "Cleaning \(count) \(noun)…"), autoClearAfter: nil)

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await ProcessActions.terminateStaleVerified(items)
            let feedback = Self.formatCleanFeedback(result)
            self.showFeedback(feedback, autoClearAfter: 12)
            self.monitor.scanNow()
        }
    }

    func popoverDidRequestSnooze(name: String) {
        let display = name == "duplicate-runtimes" ? "duplicate runtime warning" : name
        showFeedback(ActionFeedback(kind: .success, message: "Snoozed \(display) for 1 hour"), autoClearAfter: 6)
        monitor.snooze(name: name, duration: 3600)
    }

    func popoverDidDismissFeedback() {
        feedbackDismissWorkItem?.cancel()
        feedbackDismissWorkItem = nil
        activeFeedback = nil
        if popover.isShown, let vc = popover.contentViewController as? PopoverViewController {
            vc.updateFeedbackOnly(nil)
            popover.contentSize = vc.preferredContentSize
        }
    }

    private static func formatCleanFeedback(_ result: CleanResult) -> ActionFeedback {
        if result.terminated > 0 && result.failed == 0 {
            let noun = result.terminated == 1 ? "stale helper" : "stale helpers"
            let mem = Formatting.memory(bytes: result.freedBytes)
            let extra = result.alreadyGone > 0 ? " (\(result.alreadyGone) already exited)" : ""
            return ActionFeedback(kind: .success, message: "Cleaned \(result.terminated) \(noun) (~\(mem))\(extra)")
        }
        if result.terminated == 0 && result.alreadyGone > 0 && result.failed == 0 {
            let noun = result.alreadyGone == 1 ? "stale helper" : "stale helpers"
            return ActionFeedback(kind: .success, message: "\(result.alreadyGone) \(noun) already exited")
        }
        if result.failed > 0 && result.succeededTotal > 0 {
            return ActionFeedback(
                kind: .warning,
                message: "Cleaned \(result.succeededTotal) of \(result.targeted) (\(result.failed) still running)"
            )
        }
        let noun = result.targeted == 1 ? "stale helper" : "stale helpers"
        return ActionFeedback(kind: .warning, message: "Couldn't stop \(result.targeted) \(noun)")
    }

    func popoverDidRequestShowProcessMenu(sample s: ProcessSample, from view: NSView) {
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(disabledInfo("PID \(s.pid)  •  \(s.name)  •  \(Formatting.memory(bytes: s.residentBytes))"))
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

        sub.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    func popoverDidRequestShowWatchlistMenu(match: WatchlistMatch, from view: NSView) {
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

        sub.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    func popoverDidRequestShowAssertionMenu(assertion: SleepAssertion, from view: NSView) {
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(disabledInfo("PID \(assertion.pid)  •  \(assertion.assertionType)"))
        sub.addItem(.separator())

        if ProcessActions.isSystemProtected(pid: assertion.pid) {
            sub.addItem(disabledInfo("System process (cannot quit)"))
        } else {
            let quit = makeActionItem("Quit \(assertion.processName)", action: #selector(quitAssertionApp(_:)))
            quit.representedObject = assertion
            sub.addItem(quit)
        }

        let snooze = makeActionItem("Snooze 1 hour", action: #selector(snoozeItem(_:)))
        snooze.representedObject = assertion.processName
        sub.addItem(snooze)

        let ignore = makeActionItem("Always ignore \(assertion.processName)", action: #selector(ignoreItem(_:)))
        ignore.representedObject = assertion.processName
        sub.addItem(ignore)

        sub.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 4), in: view)
    }

    // MARK: - Settings Menu

    private func buildSettingsMenu() -> NSMenu {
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
        watchSub.addItem(makeActionItem("Add App…", action: #selector(pickAppForWatchlist)))
        watchSub.addItem(.separator())
        if settings.watchlistApps.isEmpty {
            watchSub.addItem(disabledInfo("No apps watched yet"))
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

        return sub
    }

    // MARK: - Helpers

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

    // MARK: - Menu Selectors

    @objc private func openCustomRulesFile() {
        popover.performClose(nil)
        ProcessActions.openCustomRulesFile()
    }

    @objc private func toggleAutoCheckUpdates() {
        updates.automaticallyChecks.toggle()
    }

    @objc private func toggleAutoDownloadUpdates() {
        updates.automaticallyDownloads.toggle()
    }

    @objc private func quitWatchlistApp(_ sender: NSMenuItem) {
        guard let match = sender.representedObject as? WatchlistMatch else { return }
        popoverDidRequestQuitApp(name: match.appName, pid: match.representativePID)
    }

    @objc private func quitAssertionApp(_ sender: NSMenuItem) {
        guard let assertion = sender.representedObject as? SleepAssertion else { return }
        popoverDidRequestQuitApp(name: assertion.processName, pid: assertion.pid)
    }

    @objc private func quitSampleApp(_ sender: NSMenuItem) {
        guard let sample = sender.representedObject as? ProcessSample,
              let appName = sample.appName else { return }
        popoverDidRequestQuitApp(name: appName, pid: sample.pid)
    }

    @objc private func terminateSample(_ sender: NSMenuItem) {
        guard let sample = sender.representedObject as? ProcessSample else { return }
        showFeedback(ActionFeedback(kind: .working, message: "Terminating \(sample.displayName) (PID \(sample.pid))…"), autoClearAfter: nil)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await ProcessActions.terminateSingleVerified(sample: sample)
            if result.terminated > 0 {
                self.showFeedback(ActionFeedback(kind: .success, message: "Terminated \(sample.displayName) (PID \(sample.pid))"), autoClearAfter: 8)
            } else if result.alreadyGone > 0 {
                self.showFeedback(ActionFeedback(kind: .success, message: "\(sample.displayName) already exited"), autoClearAfter: 6)
            } else {
                self.showFeedback(ActionFeedback(kind: .warning, message: "Couldn't terminate \(sample.displayName) (PID \(sample.pid))"), autoClearAfter: 10)
            }
            self.monitor.scanNow()
        }
    }

    @objc private func snoozeItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        popoverDidRequestSnooze(name: name)
    }

    @objc private func ignoreItem(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            if !s.ignoredNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                s.ignoredNames.append(name)
            }
        }
        showFeedback(ActionFeedback(kind: .success, message: "Always ignoring \(name)"), autoClearAfter: 6)
        monitor.scanNow()
    }

    @objc private func pickAppForWatchlist() {
        popover.performClose(nil)
        let panel = NSOpenPanel()
        panel.title = "Add App to LeanBattery Watchlist"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var name = url.deletingPathExtension().lastPathComponent
        if name == "Docker" { name = "Docker Desktop" }
        if name == "Visual Studio Code" { name = "VS Code" }
        guard name != "LeanBattery", !name.isEmpty else { return }

        persist { s in
            if !s.watchlistApps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                s.watchlistApps.append(name)
            }
        }
        storeFeedback(ActionFeedback(kind: .success, message: "Added \(name) to watchlist"), autoClearAfter: 8)
        monitor.scanNow()
    }

    @objc private func addToWatchlist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            if !s.watchlistApps.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                s.watchlistApps.append(name)
            }
        }
        showFeedback(ActionFeedback(kind: .success, message: "Added \(name) to watchlist"), autoClearAfter: 6)
        monitor.scanNow()
    }

    @objc private func removeFromWatchlist(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        persist { s in
            s.watchlistApps.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        }
        showFeedback(ActionFeedback(kind: .success, message: "Removed \(name) from watchlist"), autoClearAfter: 6)
        monitor.scanNow()
    }

    @objc private func setDisplayMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let mode = MenuBarDisplayMode(rawValue: raw) else { return }
        persist { $0.menuBarDisplayMode = mode }
        showFeedback(ActionFeedback(kind: .success, message: "Menu bar: \(mode.label)"), autoClearAfter: 5)
    }

    @objc private func setPollInterval(_ sender: NSMenuItem) {
        persist { $0.pollIntervalSeconds = sender.tag }
        showFeedback(ActionFeedback(kind: .success, message: "Poll interval: \(sender.tag)s"), autoClearAfter: 5)
    }

    @objc private func setCPUThreshold(_ sender: NSMenuItem) {
        persist { $0.cpuThresholdPercent = Double(sender.tag) }
        showFeedback(ActionFeedback(kind: .success, message: "CPU alert threshold: ≥ \(sender.tag)%"), autoClearAfter: 5)
    }

    @objc private func toggleAIToolRules() {
        persist { $0.enableAIToolStaleRules.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Stale AI helpers: \(settings.enableAIToolStaleRules ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleDevServerRules() {
        persist { $0.enableDevServerStaleRules.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Idle dev servers: \(settings.enableDevServerStaleRules ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleDuplicateRuntimes() {
        persist { $0.warnDuplicateRuntimes.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Duplicate runtimes warning: \(settings.warnDuplicateRuntimes ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleSleepBlockers() {
        persist { $0.warnSleepBlockers.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Sleep blockers warning: \(settings.warnSleepBlockers ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleHighBrightness() {
        persist { $0.warnHighBrightness.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "High brightness nudge: \(settings.warnHighBrightness ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleThermalPressure() {
        persist { $0.warnThermalPressure.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Thermal pressure warning: \(settings.warnThermalPressure ? "On" : "Off")"), autoClearAfter: 5)
        monitor.scanNow()
    }

    @objc private func toggleNotify() {
        persist { $0.notifyOnBatterySwitch.toggle() }
        showFeedback(ActionFeedback(kind: .success, message: "Unplug notifications: \(settings.notifyOnBatterySwitch ? "On" : "Off")"), autoClearAfter: 5)
    }

    @objc private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
                showFeedback(ActionFeedback(kind: .success, message: "Launch at Login: Off"), autoClearAfter: 5)
            } else {
                try service.register()
                showFeedback(ActionFeedback(kind: .success, message: "Launch at Login: On"), autoClearAfter: 5)
            }
        } catch {
            showFeedback(ActionFeedback(kind: .warning, message: "Could not update Launch at Login"), autoClearAfter: 6)
        }
    }

    @objc private func resetIgnored() {
        persist { $0.ignoredNames = AppSettings.defaultIgnored }
        showFeedback(ActionFeedback(kind: .success, message: "Reset ignored processes"), autoClearAfter: 6)
        monitor.scanNow()
    }

    @objc private func resetDefaults() {
        persist { $0 = .default }
        showFeedback(ActionFeedback(kind: .success, message: "Restored default settings"), autoClearAfter: 6)
        monitor.scanNow()
    }

    @objc private func quitSelf() {
        NSApplication.shared.terminate(nil)
    }
}
