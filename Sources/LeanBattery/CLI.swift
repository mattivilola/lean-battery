import AppKit
import Foundation
import LeanBatteryCore

/// Headless CLI mode for scripting, Alfred, and Raycast.
/// Runs before `NSApplication` starts when invoked with `--status`, `--clean`, `--version`, or `--help`.
enum CLI {
    private static let knownFlags: Set<String> = [
        "--status", "--clean", "--version", "-v", "--help", "-h",
    ]

    /// Returns an exit code if CLI arguments were handled, or `nil` to launch the menu bar app normally.
    @MainActor
    static func handleIfRequested(arguments: [String] = CommandLine.arguments) -> Int32? {
        let args = Array(arguments.dropFirst().filter { !$0.hasPrefix("-psn_") })
        guard let first = args.first, knownFlags.contains(first) else {
            return nil
        }

        switch first {
        case "--help", "-h":
            printHelp()
            return 0
        case "--version", "-v":
            print("LeanBattery \(appVersion())")
            return 0
        case "--status":
            let asJSON = args.contains("--json")
            return runStatus(asJSON: asJSON)
        case "--clean":
            let dryRun = args.contains("--dry-run")
            let includeWatchlist = args.contains("--include-watchlist")
            return runClean(dryRun: dryRun, includeWatchlist: includeWatchlist)
        default:
            return nil
        }
    }

    private static func appVersion() -> String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.3.1"
    }

    private static func printHelp() {
        print("""
        LeanBattery \(appVersion()) — ultra-lean macOS battery guard

        Usage:
          LeanBattery                       Launch menu bar app
          LeanBattery --status [--json]     Print battery snapshot, alerts, and top CPU processes
          LeanBattery --clean [options]     Terminate stale background helpers (PID-verified SIGTERM)
            --dry-run                       Show what would be stopped without signaling anything
            --include-watchlist             Also gracefully quit running watchlist apps
          LeanBattery --version             Print version
          LeanBattery --help                Show this help

        Tip: Symlink into PATH for quick use:
          ln -sf /Applications/LeanBattery.app/Contents/MacOS/LeanBattery /usr/local/bin/leanbattery
        """)
    }

    private static func captureReport(measureCPU: Bool) -> AnalysisReport {
        let settings = SettingsStore().load()
        let sampler = ProcessSampler(currentUserOnly: true)
        var analyzer = ProcessAnalyzer()
        let rules = CustomRulesLoader().loadRules()

        if measureCPU {
            _ = sampler.sample()
            Thread.sleep(forTimeInterval: 0.6)
        }

        let now = Date()
        let battery = BatteryReader.read(now: now)
        let samples = sampler.sample(now: now)
        let sleepAssertions = settings.warnSleepBlockers ? SystemSignals.readSleepBlockers() : []
        let brightness = settings.warnHighBrightness ? SystemSignals.readBrightness() : nil
        let thermal = SystemSignals.currentThermalLevel()

        // In one-shot CLI mode, also show anything currently above threshold.
        var cliSettings = settings
        cliSettings.sustainedSampleCount = 1

        return analyzer.analyze(
            samples: samples,
            battery: battery,
            settings: cliSettings,
            sleepAssertions: sleepAssertions,
            brightness: brightness,
            thermalLevel: thermal,
            customRules: rules,
            now: now
        )
    }

    private static func runStatus(asJSON: Bool) -> Int32 {
        let report = captureReport(measureCPU: true)
        let b = report.battery

        if asJSON {
            var payload: [String: Any] = [
                "version": appVersion(),
                "source": b.source.rawValue,
                "chargePercent": b.chargePercent,
                "isCharging": b.isCharging,
                "isLowPowerMode": b.isLowPowerMode,
                "thermalLevel": report.thermalLevel.rawValue,
                "alertCount": report.totalAlertCount,
                "watchlist": report.watchlistMatches.map {
                    ["app": $0.appName, "cpu": round1($0.totalCPUPercent), "memoryMB": round1($0.totalMemoryMB)]
                },
                "staleHelpers": report.staleProcesses.map {
                    ["pid": $0.sample.pid, "reason": $0.reason.label, "ageSeconds": Int($0.ageSeconds), "memoryMB": round1($0.sample.memoryMB)]
                },
                "sleepBlockers": report.sleepAssertions.map {
                    ["pid": $0.pid, "process": $0.processName, "type": $0.assertionType, "reason": $0.reason]
                },
                "topProcesses": report.topProcesses.map {
                    ["pid": $0.pid, "name": $0.displayName, "cpu": round1($0.cpuPercent), "memoryMB": round1($0.memoryMB)]
                },
            ]
            if let w = b.displayWatts { payload["watts"] = round1(w) }
            if let mins = b.timeRemainingMinutes { payload["timeRemainingMinutes"] = mins }
            if let dup = report.duplicateRuntimes { payload["duplicateRuntimes"] = dup.runtimes.map(\.appName) }
            if let br = report.brightness {
                var bd: [String: Any] = ["percent": br.percent, "isHigh": report.isHighBrightness]
                if let n = br.nits { bd["nits"] = n }
                payload["brightness"] = bd
            }

            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]),
               let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            return 0
        }

        let sourceLabel = b.source == .battery ? "Battery" : (b.isCharging ? "Charging" : "AC Power")
        let watts = b.displayWatts.map { " · \(Formatting.watts($0))" } ?? ""
        print("\(sourceLabel): \(b.chargePercent)%\(watts)  (remaining: \(b.formattedTimeRemaining), Low Power: \(b.isLowPowerMode ? "On" : "Off"), Thermal: \(report.thermalLevel.rawValue))")

        if let br = report.brightness {
            let nits = br.nits.map { " · \($0) nits" } ?? ""
            let flag = report.isHighBrightness ? " [HIGH]" : ""
            print("Brightness: \(br.percent)%\(nits)\(flag)")
        }

        if let dup = report.duplicateRuntimes {
            print("WARNING — Duplicate container runtimes: \(dup.summary)")
        }

        if !report.sleepAssertions.isEmpty {
            print("Preventing sleep (\(report.sleepAssertions.count)):")
            for a in report.sleepAssertions {
                print("  • \(a.processName) (PID \(a.pid)): \(a.reason)")
            }
        }

        if !report.watchlistMatches.isEmpty {
            print("Watchlist apps running (\(report.watchlistMatches.count)):")
            for m in report.watchlistMatches {
                print("  • \(m.appName) (\(Formatting.cpu(m.totalCPUPercent)), \(Formatting.memory(bytes: m.totalResidentBytes)))")
            }
        }

        if !report.staleProcesses.isEmpty {
            print("Stale helpers (\(report.staleProcesses.count), ~\(String(format: "%.0f", report.totalStaleMemoryMB)) MB):")
            for g in report.staleGroups {
                let oldest = g.items.first.map { Formatting.age(seconds: $0.ageSeconds) } ?? ""
                print("  • \(g.items.count)× \(g.reason.label) (up to \(oldest))")
            }
        }

        if !report.topProcesses.isEmpty {
            print("Top CPU:")
            for s in report.topProcesses.prefix(5) {
                print("  • \(Formatting.cpu(s.cpuPercent))  \(s.displayName) (\(Formatting.memory(bytes: s.residentBytes)), PID \(s.pid))")
            }
        }

        if report.totalAlertCount == 0 {
            print("Status: All clear.")
        }
        return 0
    }

    @MainActor
    private static func runClean(dryRun: Bool, includeWatchlist: Bool) -> Int32 {
        let report = captureReport(measureCPU: true)
        let prefix = dryRun ? "[dry-run] Would " : ""

        var actions = 0
        if includeWatchlist {
            for m in report.watchlistMatches {
                print("\(prefix)quit \(m.appName) (PID \(m.representativePID))")
                if !dryRun {
                    ProcessActions.quitApp(named: m.appName, representativePID: m.representativePID)
                }
                actions += 1
            }
        }

        for sp in report.staleProcesses {
            print("\(prefix)terminate PID \(sp.sample.pid) — \(sp.reason.label) (\(Formatting.age(seconds: sp.ageSeconds)))")
        }

        if dryRun {
            actions += report.staleProcesses.count
        } else if !report.staleProcesses.isEmpty {
            let result = ProcessActions.terminateStaleSync(report.staleProcesses)
            actions += result.terminated
            if result.failed > 0 {
                print("Warning: \(result.failed) stale process(es) could not be stopped.")
            }
        }

        if actions == 0 {
            print("Nothing stale to clean.")
        } else {
            print(dryRun ? "[dry-run] \(actions) item(s) matched." : "Done — stopped \(actions) item(s).")
        }
        return 0
    }

    private static func round1(_ v: Double) -> Double {
        (v * 10.0).rounded() / 10.0
    }
}
