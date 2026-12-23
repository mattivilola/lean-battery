import Foundation
import XCTest
@testable import LeanBatteryCore

final class AnalyzerTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_600_000)

    private func makeBattery(source: PowerSource = .battery) -> BatterySnapshot {
        BatterySnapshot(
            timestamp: now,
            source: source,
            chargePercent: 60,
            isCharging: source == .ac,
            batteryWatts: source == .battery ? -14.5 : 45.0,
            systemLoadWatts: 14.5,
            timeRemainingMinutes: 180,
            cycleCount: 120,
            maxCapacityPercent: 92,
            isLowPowerMode: true
        )
    }

    private func makeSample(
        pid: pid_t,
        ppid: pid_t = 1,
        ageSeconds: TimeInterval = 60,
        name: String = "worker",
        appName: String? = nil,
        path: String = "/usr/bin/worker",
        cmd: String = "",
        cpu: Double = 0.0,
        rssMB: Double = 50
    ) -> ProcessSample {
        ProcessSample(
            pid: pid,
            ppid: ppid,
            startTime: Int64(now.timeIntervalSince1970 - ageSeconds),
            name: name,
            appName: appName,
            executablePath: path,
            commandLine: cmd,
            cpuPercent: cpu,
            residentBytes: UInt64(rssMB * 1024 * 1024)
        )
    }

    func testSustainedCPUIgnoresBriefSpikes() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.cpuThresholdPercent = 15
        settings.sustainedSampleCount = 3

        let hot = [makeSample(pid: 100, name: "swiftc", cpu: 80)]
        let cool = [makeSample(pid: 100, name: "swiftc", cpu: 2)]

        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        XCTAssertTrue(analyzer.analyze(samples: cool, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        _ = analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now)
        let third = analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now)
        XCTAssertEqual(third.heavyAlerts.count, 1)
        XCTAssertEqual(third.heavyAlerts.first?.consecutiveSamples, 3)
    }

    func testPIDReuseResetsStreak() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.sustainedSampleCount = 2

        let oldProc = [makeSample(pid: 200, ageSeconds: 1000, name: "old", cpu: 50)]
        let recycledProc = [makeSample(pid: 200, ageSeconds: 5, name: "new", cpu: 50)]

        _ = analyzer.analyze(samples: oldProc, battery: makeBattery(), settings: settings, now: now)
        let report = analyzer.analyze(samples: recycledProc, battery: makeBattery(), settings: settings, now: now)
        XCTAssertTrue(report.heavyAlerts.isEmpty)
    }

    func testSnoozeAndIgnoreSuppressAlerts() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.sustainedSampleCount = 1

        let s = [makeSample(pid: 300, name: "GitKraken Helper", appName: "GitKraken", cpu: 45)]
        XCTAssertEqual(analyzer.analyze(samples: s, battery: makeBattery(), settings: settings, now: now).heavyAlerts.count, 1)

        analyzer.snooze(name: "GitKraken", for: 3600, now: now)
        let snoozedReport = analyzer.analyze(samples: s, battery: makeBattery(), settings: settings, now: now)
        XCTAssertTrue(snoozedReport.heavyAlerts.isEmpty)
        XCTAssertTrue(snoozedReport.watchlistMatches.isEmpty)

        let later = now.addingTimeInterval(3601)
        let expiredReport = analyzer.analyze(samples: s, battery: makeBattery(), settings: settings, now: later)
        XCTAssertEqual(expiredReport.heavyAlerts.count, 1)
    }

    func testDetectsStaleAIToolCrashpadAndDuplicateMCPAcrossTools() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.staleMCPMinAgeSeconds = 7200
        settings.keepNewestMCPCount = 2

        let samples: [ProcessSample] = [
            // Active ChatGPT app started 3 days ago
            makeSample(pid: 10, ppid: 1, ageSeconds: 3 * 86400, name: "ChatGPT", appName: "ChatGPT",
                       path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"),
            // Paired crashpad handler -> KEEP
            makeSample(pid: 11, ppid: 1, ageSeconds: 3 * 86400, name: "browser_crashpad_handler",
                       path: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/browser_crashpad_handler"),
            // Orphaned Codex crashpad (8 days old) -> FLAG
            makeSample(pid: 12, ppid: 1, ageSeconds: 8 * 86400, name: "browser_crashpad_handler",
                       path: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/browser_crashpad_handler"),
            // Orphaned Cursor crashpad (app not running, 1h old) -> FLAG
            makeSample(pid: 13, ppid: 1, ageSeconds: 3600, name: "chrome_crashpad_handler",
                       path: "/Applications/Cursor.app/Contents/Frameworks/chrome_crashpad_handler"),
            // 2 recent idle Codex MCP servers -> KEEP
            makeSample(pid: 20, ppid: 10, ageSeconds: 600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            makeSample(pid: 21, ppid: 10, ageSeconds: 1800, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            // 1 old idle duplicate Codex MCP server -> FLAG
            makeSample(pid: 22, ppid: 10, ageSeconds: 20 * 3600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            // 1 old BUSY Codex MCP server -> KEEP
            makeSample(pid: 23, ppid: 10, ageSeconds: 20 * 3600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 2.5),
            // 1 old idle Claude MCP server (only 1 instance, keepNewest=2) -> KEEP
            makeSample(pid: 24, ppid: 1, ageSeconds: 20 * 3600, name: "node",
                       cmd: "node /Users/matti/.claude/plugins/mcp-server-fs.js", cpu: 0.0),
            // Active SSH proxy -> KEEP
            makeSample(pid: 30, ppid: 10, ageSeconds: 3600, name: "ssh",
                       cmd: "ssh host exec codex app-server proxy", cpu: 0.0),
        ]

        let report = analyzer.analyze(samples: samples, battery: makeBattery(), settings: settings, now: now)
        let stalePIDs = Set(report.staleProcesses.map(\.sample.pid))
        XCTAssertEqual(stalePIDs, [12, 13, 22])
    }

    func testDetectsForgottenDevServers() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.staleDevServerMinAgeSeconds = 7200

        let samples: [ProcessSample] = [
            // Idle Vite running 4 hours -> FLAG
            makeSample(pid: 40, ageSeconds: 4 * 3600, name: "node",
                       cmd: "node /Users/matti/app/node_modules/.bin/vite --port 5173", cpu: 0.1),
            // Active Next.js running 4 hours -> KEEP
            makeSample(pid: 41, ageSeconds: 4 * 3600, name: "node",
                       cmd: "node /Users/matti/app/node_modules/.bin/next dev", cpu: 4.0),
            // Idle Vite running only 10 min -> KEEP
            makeSample(pid: 42, ageSeconds: 600, name: "node",
                       cmd: "node /Users/matti/app/node_modules/.bin/vite", cpu: 0.0),
        ]

        let report = analyzer.analyze(samples: samples, battery: makeBattery(), settings: settings, now: now)
        XCTAssertEqual(report.staleProcesses.map(\.sample.pid), [40])
        XCTAssertEqual(report.staleProcesses.first?.reason, .forgottenDevServer(kind: "Vite"))
    }

    func testDetectsDuplicateContainerRuntimes() {
        var analyzer = ProcessAnalyzer()
        let settings = AppSettings.default

        let single = [makeSample(pid: 50, name: "OrbStack Helper", appName: "OrbStack", cpu: 2.0)]
        XCTAssertNil(analyzer.analyze(samples: single, battery: makeBattery(), settings: settings, now: now).duplicateRuntimes)

        let both = single + [makeSample(pid: 51, name: "com.docker.backend", appName: "Docker Desktop", cpu: 3.0)]
        let report = analyzer.analyze(samples: both, battery: makeBattery(), settings: settings, now: now)
        XCTAssertEqual(report.duplicateRuntimes?.runtimes.count, 2)
    }

    func testSleepBlockersBrightnessAndThermal() {
        var analyzer = ProcessAnalyzer()
        let settings = AppSettings.default

        let assertions = [
            SleepAssertion(pid: 60, processName: "caffeinate", assertionType: "PreventUserIdleSystemSleep", reason: "caffeinate command-line tool"),
        ]
        let bright = BrightnessInfo(percent: 55, nits: 390)

        let report = analyzer.analyze(
            samples: [],
            battery: makeBattery(),
            settings: settings,
            sleepAssertions: assertions,
            brightness: bright,
            thermalLevel: .serious,
            now: now
        )
        XCTAssertEqual(report.sleepAssertions.count, 1)
        XCTAssertTrue(report.isHighBrightness)
        XCTAssertTrue(report.isThermalElevated)
        XCTAssertEqual(report.totalAlertCount, 2) // 1 sleep assertion + 1 thermal
    }

    func testCustomStaleRulesAndBackwardCompatibleSettings() throws {
        var analyzer = ProcessAnalyzer()
        let rules = [
            CustomStaleRule(name: "Idle storybook", commandContains: "storybook dev", minAgeMinutes: 60, maxCPUPercent: 0.5, keepNewest: 1),
            CustomStaleRule(name: "Empty rule should be ignored"),
        ]
        let samples = [
            makeSample(pid: 70, ageSeconds: 1800, name: "node", cmd: "node storybook dev", cpu: 0.0), // newest -> keep
            makeSample(pid: 71, ageSeconds: 7200, name: "node", cmd: "node storybook dev", cpu: 0.0), // older -> flag
        ]
        let report = analyzer.analyze(samples: samples, battery: makeBattery(), settings: .default, customRules: rules, now: now)
        XCTAssertEqual(report.staleProcesses.map(\.sample.pid), [71])
        XCTAssertEqual(report.staleProcesses.first?.reason, .customRule(name: "Idle storybook"))

        // Decode legacy v0.1.0 JSON keys
        let legacyJSON = """
        {"pollIntervalSeconds":60,"cpuThresholdPercent":20,"sustainedSampleCount":2,"enableCodexStaleRules":false,"staleMCPMinAgeSeconds":3600,"keepNewestMCPCount":1,"showWattsInMenuBar":false,"notifyOnBatterySwitch":false,"watchlistApps":["Docker Desktop"],"ignoredNames":["Finder"]}
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.enableAIToolStaleRules, false)
        XCTAssertEqual(decoded.menuBarDisplayMode, .iconOnly)
        XCTAssertEqual(decoded.warnDuplicateRuntimes, true)
    }

    func testWatchlistGroupsHelpersByApp() {
        var analyzer = ProcessAnalyzer()
        let settings = AppSettings.default

        let samples: [ProcessSample] = [
            makeSample(pid: 50, ppid: 1, name: "com.docker.backend", appName: "Docker Desktop", cpu: 2.0, rssMB: 200),
            makeSample(pid: 51, ppid: 50, name: "com.docker.build", appName: "Docker Desktop", cpu: 3.5, rssMB: 300),
        ]

        let report = analyzer.analyze(samples: samples, battery: makeBattery(), settings: settings, now: now)
        XCTAssertEqual(report.watchlistMatches.count, 1)
        let match = report.watchlistMatches[0]
        XCTAssertEqual(match.appName, "Docker Desktop")
        XCTAssertEqual(match.processCount, 2)
        XCTAssertEqual(match.totalCPUPercent, 5.5, accuracy: 0.01)
        XCTAssertEqual(match.representativePID, 50)
    }

    func testFormattingHelpers() {
        XCTAssertEqual(Formatting.memory(bytes: 512 * 1024 * 1024), "512 MB")
        XCTAssertEqual(Formatting.memory(bytes: 2 * 1024 * 1024 * 1024), "2.0 GB")
        XCTAssertEqual(Formatting.age(seconds: 90), "1m")
        XCTAssertEqual(Formatting.age(seconds: 3700), "1h 1m")
        XCTAssertEqual(Formatting.age(seconds: 90000), "1d 1h")
        XCTAssertEqual(Formatting.watts(-18.67), "18.7 W")
    }

    func testProcessSamplerAliveAndUIDHelpers() {
        let myPID = getpid()
        let start = ProcessSampler.startTime(for: myPID)
        XCTAssertNotNil(start)
        if let start {
            XCTAssertTrue(ProcessSampler.isAlive(pid: myPID, startTime: start))
            XCTAssertFalse(ProcessSampler.isAlive(pid: myPID, startTime: start - 10))
        }
        XCTAssertEqual(ProcessSampler.processUID(for: myPID), getuid())
        XCTAssertFalse(ProcessSampler.isAlive(pid: 999_999, startTime: 1))
        XCTAssertNil(ProcessSampler.processUID(for: 999_999))
    }

    func testProcessSamplerDetectsTerminatedAndZombieChild() throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        proc.arguments = ["30"]
        try proc.run()
        let pid = proc.processIdentifier
        guard let start = ProcessSampler.startTime(for: pid) else {
            proc.terminate()
            XCTFail("Expected start time for running child process")
            return
        }
        XCTAssertTrue(ProcessSampler.isAlive(pid: pid, startTime: start))

        // Send SIGTERM without waiting immediately (child becomes zombie briefly until reaped).
        XCTAssertEqual(kill(pid, SIGTERM), 0)
        var exited = false
        for _ in 0..<20 {
            if !ProcessSampler.isAlive(pid: pid, startTime: start) {
                exited = true
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        proc.waitUntilExit()
        XCTAssertTrue(exited, "isAlive should return false once child exits or becomes zombie")
    }
}
