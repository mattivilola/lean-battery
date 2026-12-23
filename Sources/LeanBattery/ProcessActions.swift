import AppKit
import Darwin
import LeanBatteryCore

enum QuitOutcome: Sendable, Equatable {
    case sentQuit
    case terminated
    case systemProtected
    case notFound
    case failed
}

struct CleanResult: Sendable, Equatable {
    let targeted: Int
    let terminated: Int
    let alreadyGone: Int
    let failed: Int
    let freedBytes: UInt64

    var succeededTotal: Int { terminated + alreadyGone }
}

@MainActor
enum ProcessActions {
    /// Returns `true` when `pid` is a non-GUI process owned by another user (e.g. root daemon like `runningboardd`).
    static func isSystemProtected(pid: pid_t) -> Bool {
        if NSRunningApplication(processIdentifier: pid) != nil {
            return false
        }
        guard let uid = ProcessSampler.processUID(for: pid) else {
            return false
        }
        return uid != getuid()
    }

    /// Gracefully quits a GUI app via `NSRunningApplication.terminate()` (same as Cmd+Q),
    /// or sends SIGTERM to a user-owned CLI process (such as `caffeinate`).
    @discardableResult
    static func quitAppWithOutcome(named appName: String, representativePID: pid_t) -> QuitOutcome {
        if let app = NSRunningApplication(processIdentifier: representativePID) {
            return app.terminate() ? .sentQuit : .failed
        }

        let lower = appName.lowercased()
        let aliases: Set<String>
        if lower == "docker desktop" || lower == "docker" {
            aliases = ["docker desktop", "docker"]
        } else if lower == "vs code" || lower == "visual studio code" {
            aliases = ["vs code", "visual studio code"]
        } else {
            aliases = [lower]
        }

        var matchedAny = false
        var didTerminate = false
        for app in NSWorkspace.shared.runningApplications {
            let localized = app.localizedName?.lowercased() ?? ""
            let bundle = app.bundleURL?.deletingPathExtension().lastPathComponent.lowercased() ?? ""
            if aliases.contains(localized) || aliases.contains(bundle) {
                matchedAny = true
                if app.terminate() {
                    didTerminate = true
                }
            }
        }
        if didTerminate { return .sentQuit }
        if matchedAny { return .failed }

        // Not a GUI app: check if it is a user-owned CLI process (e.g. `caffeinate`).
        guard let uid = ProcessSampler.processUID(for: representativePID) else {
            return .notFound
        }
        if uid != getuid() {
            return .systemProtected
        }
        if kill(representativePID, SIGTERM) == 0 {
            return .terminated
        }
        return errno == ESRCH ? .notFound : .failed
    }

    /// Backward-compatible boolean wrapper around `quitAppWithOutcome`.
    @discardableResult
    static func quitApp(named appName: String, representativePID: pid_t) -> Bool {
        switch quitAppWithOutcome(named: appName, representativePID: representativePID) {
        case .sentQuit, .terminated:
            return true
        case .systemProtected, .notFound, .failed:
            return false
        }
    }

    /// Sends SIGTERM to a single process after verifying its start timestamp (prevents PID reuse accidents).
    @discardableResult
    static func terminateSafely(sample: ProcessSample) -> Bool {
        guard ProcessSampler.isAlive(pid: sample.pid, startTime: sample.startTime) else {
            return false
        }
        return kill(sample.pid, SIGTERM) == 0
    }

    /// Sends SIGTERM to a single process and verifies exit off the main actor.
    static func terminateSingleVerified(sample: ProcessSample) async -> CleanResult {
        let stale = StaleProcess(sample: sample, reason: .customRule(name: sample.displayName), ageSeconds: 0)
        return await terminateStaleVerified([stale], allowKillFallback: false)
    }

    /// Sends SIGTERM to multiple stale processes off the main thread, waits briefly for clean exit,
    /// and optionally escalates stubborn PID-verified processes to SIGKILL.
    static func terminateStaleVerified(_ items: [StaleProcess], allowKillFallback: Bool = true) async -> CleanResult {
        guard !items.isEmpty else {
            return CleanResult(targeted: 0, terminated: 0, alreadyGone: 0, failed: 0, freedBytes: 0)
        }
        return await Task.detached(priority: .userInitiated) {
            Self.runVerifiedTermination(items: items, allowKillFallback: allowKillFallback)
        }.value
    }

    /// Synchronous verified termination for headless CLI mode (`--clean`).
    static func terminateStaleSync(_ items: [StaleProcess], allowKillFallback: Bool = true) -> CleanResult {
        runVerifiedTermination(items: items, allowKillFallback: allowKillFallback)
    }

    /// Sends SIGTERM to multiple stale processes safely, returning how many were stopped.
    @discardableResult
    static func terminateStale(_ items: [StaleProcess]) -> Int {
        runVerifiedTermination(items: items, allowKillFallback: true).terminated
    }

    nonisolated private static func runVerifiedTermination(items: [StaleProcess], allowKillFallback: Bool) -> CleanResult {
        var signaled: [StaleProcess] = []
        var alreadyGone = 0
        var failed = 0
        var freedBytes: UInt64 = 0

        for item in items {
            let s = item.sample
            guard ProcessSampler.isAlive(pid: s.pid, startTime: s.startTime) else {
                alreadyGone += 1
                freedBytes &+= s.residentBytes
                continue
            }
            if kill(s.pid, SIGTERM) == 0 {
                signaled.append(item)
            } else if errno == ESRCH {
                alreadyGone += 1
                freedBytes &+= s.residentBytes
            } else {
                failed += 1
            }
        }

        if signaled.isEmpty {
            return CleanResult(
                targeted: items.count,
                terminated: 0,
                alreadyGone: alreadyGone,
                failed: failed,
                freedBytes: freedBytes
            )
        }

        // Poll briefly for graceful exit (up to ~360ms, returning early as soon as all exit).
        var stillAlive = signaled
        for _ in 0..<4 {
            Thread.sleep(forTimeInterval: 0.09)
            stillAlive = stillAlive.filter { ProcessSampler.isAlive(pid: $0.sample.pid, startTime: $0.sample.startTime) }
            if stillAlive.isEmpty { break }
        }

        // Escalate stubborn stale helpers to SIGKILL after re-verifying exact (pid, startTime).
        if allowKillFallback && !stillAlive.isEmpty {
            for item in stillAlive {
                let s = item.sample
                if ProcessSampler.isAlive(pid: s.pid, startTime: s.startTime) {
                    _ = kill(s.pid, SIGKILL)
                }
            }
            for _ in 0..<3 {
                Thread.sleep(forTimeInterval: 0.07)
                stillAlive = stillAlive.filter { ProcessSampler.isAlive(pid: $0.sample.pid, startTime: $0.sample.startTime) }
                if stillAlive.isEmpty { break }
            }
        }

        let alivePIDs = Set(stillAlive.map(\.sample.pid))
        var terminated = 0
        for item in signaled {
            if alivePIDs.contains(item.sample.pid) {
                failed += 1
            } else {
                terminated += 1
                freedBytes &+= item.sample.residentBytes
            }
        }

        return CleanResult(
            targeted: items.count,
            terminated: terminated,
            alreadyGone: alreadyGone,
            failed: failed,
            freedBytes: freedBytes
        )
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
