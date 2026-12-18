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

        // 2 hot samples -> not flagged yet
        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)

        // Drops back down -> resets streak
        XCTAssertTrue(analyzer.analyze(samples: cool, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)
        XCTAssertTrue(analyzer.analyze(samples: hot, battery: makeBattery(), settings: settings, now: now).heavyAlerts.isEmpty)

        // 3 consecutive hot samples -> flagged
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

        // After snooze expires
        let later = now.addingTimeInterval(3601)
        let expiredReport = analyzer.analyze(samples: s, battery: makeBattery(), settings: settings, now: later)
        XCTAssertEqual(expiredReport.heavyAlerts.count, 1)
    }

    func testDetectsStaleCodexCrashpadAndDuplicateMCPWithoutTouchingActive() {
        var analyzer = ProcessAnalyzer()
        var settings = AppSettings.default
        settings.staleMCPMinAgeSeconds = 7200
        settings.keepNewestMCPCount = 2

        let samples: [ProcessSample] = [
            // Active ChatGPT app started 3 days ago
            makeSample(pid: 10, ppid: 1, ageSeconds: 3 * 86400, name: "ChatGPT", appName: "ChatGPT",
                       path: "/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"),
            // Paired crashpad handler (same age) -> MUST KEEP
            makeSample(pid: 11, ppid: 1, ageSeconds: 3 * 86400, name: "browser_crashpad_handler",
                       path: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/browser_crashpad_handler"),
            // Orphaned crashpad handler (8 days old) -> MUST FLAG
            makeSample(pid: 12, ppid: 1, ageSeconds: 8 * 86400, name: "browser_crashpad_handler",
                       path: "/Applications/ChatGPT.app/Contents/Frameworks/Codex Framework.framework/Helpers/browser_crashpad_handler"),
            // 2 recent idle MCP servers -> MUST KEEP
            makeSample(pid: 20, ppid: 10, ageSeconds: 600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            makeSample(pid: 21, ppid: 10, ageSeconds: 1800, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            // 1 old idle duplicate MCP server -> MUST FLAG
            makeSample(pid: 22, ppid: 10, ageSeconds: 20 * 3600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 0.0),
            // 1 old BUSY MCP server -> MUST KEEP
            makeSample(pid: 23, ppid: 10, ageSeconds: 20 * 3600, name: "node",
                       cmd: "node /Users/matti/.codex/plugins/cache/openai/codex-security/0.1/mcp/server.mjs --stdio", cpu: 2.5),
            // Active SSH proxy -> MUST KEEP
            makeSample(pid: 30, ppid: 10, ageSeconds: 3600, name: "ssh",
                       cmd: "ssh host exec codex app-server proxy", cpu: 0.0),
        ]

        let report = analyzer.analyze(samples: samples, battery: makeBattery(), settings: settings, now: now)
        let stalePIDs = Set(report.staleProcesses.map(\.sample.pid))
        XCTAssertEqual(stalePIDs, [12, 22])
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
}
