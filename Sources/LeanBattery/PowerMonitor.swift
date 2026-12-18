import Foundation
import IOKit.ps
import LeanBatteryCore

/// Event-driven monitor that completely suspends polling on AC power (0.0% CPU)
/// and uses a coalesced utility-QoS timer while on battery.
final class PowerMonitor: @unchecked Sendable {
    typealias ReportHandler = @MainActor @Sendable (AnalysisReport, Bool /* switchedToBattery */) -> Void

    private let queue = DispatchQueue(label: "com.mattivilola.leanbattery.monitor", qos: .utility)
    private let sampler = ProcessSampler(currentUserOnly: true)
    private let customRulesLoader = CustomRulesLoader()
    private var analyzer = ProcessAnalyzer()
    private var settings: AppSettings
    private let onReport: ReportHandler

    private var timer: DispatchSourceTimer?
    private var runLoopSource: CFRunLoopSource?
    private var lastPowerSource: PowerSource = .unknown
    private var latestReport: AnalysisReport?
    private var lowPowerObserver: NSObjectProtocol?
    private var thermalObserver: NSObjectProtocol?

    init(settings: AppSettings, onReport: @escaping ReportHandler) {
        self.settings = settings
        self.onReport = onReport
    }

    func start() {
        // Register IOKit power source notification on main run loop (zero polling).
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(ctx).takeUnretainedValue()
            monitor.handlePowerSourceChange()
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }

        // Observe Low Power Mode and thermal pressure changes (zero polling).
        lowPowerObserver = NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refreshBatteryOnly()
        }

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.refreshBatteryOnly()
        }

        handlePowerSourceChange(isInitial: true)
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let observer = lowPowerObserver {
            NotificationCenter.default.removeObserver(observer)
            lowPowerObserver = nil
        }
        if let observer = thermalObserver {
            NotificationCenter.default.removeObserver(observer)
            thermalObserver = nil
        }
    }

    func updateSettings(_ newSettings: AppSettings) {
        queue.async { [weak self] in
            guard let self else { return }
            let intervalChanged = self.settings.pollIntervalSeconds != newSettings.pollIntervalSeconds
            self.settings = newSettings
            if intervalChanged && self.lastPowerSource == .battery {
                self.startTimerLocked()
            }
        }
    }

    func snooze(name: String, duration: TimeInterval = 3600) {
        queue.async { [weak self] in
            guard let self else { return }
            self.analyzer.snooze(name: name, for: duration)
            self.runScanLocked(switchedToBattery: false)
        }
    }

    func scanNow() {
        queue.async { [weak self] in
            guard let self else { return }
            self.runScanLocked(switchedToBattery: false)
        }
    }

    func refreshBatteryOnly() {
        queue.async { [weak self] in
            guard let self else { return }
            let battery = BatteryReader.read()
            let thermal = SystemSignals.currentThermalLevel()
            let isThermalElevated = self.settings.warnThermalPressure && thermal.isElevated
            let report: AnalysisReport
            if let prev = self.latestReport {
                report = AnalysisReport(
                    timestamp: battery.timestamp,
                    battery: battery,
                    heavyAlerts: prev.heavyAlerts,
                    staleProcesses: prev.staleProcesses,
                    watchlistMatches: prev.watchlistMatches,
                    topProcesses: prev.topProcesses,
                    sleepAssertions: prev.sleepAssertions,
                    duplicateRuntimes: prev.duplicateRuntimes,
                    brightness: prev.brightness,
                    isHighBrightness: prev.isHighBrightness,
                    thermalLevel: thermal,
                    isThermalElevated: isThermalElevated
                )
            } else {
                report = AnalysisReport(
                    timestamp: battery.timestamp,
                    battery: battery,
                    heavyAlerts: [],
                    staleProcesses: [],
                    watchlistMatches: [],
                    topProcesses: [],
                    thermalLevel: thermal,
                    isThermalElevated: isThermalElevated
                )
            }
            self.latestReport = report
            let handler = self.onReport
            Task { @MainActor in handler(report, false) }
        }
    }

    func snapshotReport() -> AnalysisReport? {
        queue.sync { latestReport }
    }

    private func handlePowerSourceChange(isInitial: Bool = false) {
        queue.async { [weak self] in
            guard let self else { return }
            let battery = BatteryReader.read()
            let current = battery.source
            let switchedToBattery = !isInitial && self.lastPowerSource == .ac && current == .battery
            let changed = current != self.lastPowerSource
            self.lastPowerSource = current

            if current == .battery {
                if changed || isInitial {
                    self.analyzer.resetStreaks()
                    // Seed CPU baseline immediately and run a first pass (catches watchlist & stale processes right away).
                    self.runScanLocked(switchedToBattery: switchedToBattery, prefetchedBattery: battery)
                    self.startTimerLocked()
                }
            } else {
                // On AC power: stop timer completely for 0.0% idle CPU.
                self.timer?.cancel()
                self.timer = nil
                self.sampler.reset()
                self.analyzer.resetStreaks()
                let idleReport = AnalysisReport(
                    timestamp: battery.timestamp,
                    battery: battery,
                    heavyAlerts: [],
                    staleProcesses: [],
                    watchlistMatches: [],
                    topProcesses: []
                )
                self.latestReport = idleReport
                let handler = self.onReport
                Task { @MainActor in handler(idleReport, false) }
            }
        }
    }

    private func startTimerLocked() {
        timer?.cancel()
        let interval = max(10, settings.pollIntervalSeconds)
        let leeway = min(15, max(5, interval / 3))
        let t = DispatchSource.makeTimerSource(flags: [], queue: queue)
        t.schedule(
            deadline: .now() + .seconds(interval),
            repeating: .seconds(interval),
            leeway: .seconds(leeway)
        )
        t.setEventHandler { [weak self] in
            self?.runScanLocked(switchedToBattery: false)
        }
        t.resume()
        timer = t
    }

    private func runScanLocked(switchedToBattery: Bool, prefetchedBattery: BatterySnapshot? = nil) {
        let now = Date()
        let battery = prefetchedBattery ?? BatteryReader.read(now: now)
        let samples = sampler.sample(now: now)
        let sleepAssertions = settings.warnSleepBlockers ? SystemSignals.readSleepBlockers() : []
        let brightness = settings.warnHighBrightness ? SystemSignals.readBrightness() : nil
        let thermal = SystemSignals.currentThermalLevel()
        let customRules = customRulesLoader.loadRules()

        let report = analyzer.analyze(
            samples: samples,
            battery: battery,
            settings: settings,
            sleepAssertions: sleepAssertions,
            brightness: brightness,
            thermalLevel: thermal,
            customRules: customRules,
            now: now
        )
        latestReport = report
        let handler = onReport
        Task { @MainActor in handler(report, switchedToBattery) }
    }
}
