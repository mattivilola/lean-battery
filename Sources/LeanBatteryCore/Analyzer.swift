import Foundation

/// Pure, deterministic analyzer that identifies sustained-high CPU processes,
/// battery-watchlist apps, and stale background helpers.
public struct ProcessAnalyzer: Sendable {
    private var streaks: [ProcessKey: Int] = [:]
    private var snoozedUntil: [String: Date] = [:]

    public init() {}

    public mutating func resetStreaks() {
        streaks.removeAll()
    }

    public mutating func snooze(name: String, for duration: TimeInterval = 3600, now: Date = Date()) {
        snoozedUntil[name.lowercased()] = now.addingTimeInterval(duration)
    }

    public mutating func clearExpiredSnoozes(now: Date = Date()) {
        snoozedUntil = snoozedUntil.filter { $0.value > now }
    }

    public func isSnoozed(name: String, now: Date = Date()) -> Bool {
        guard let until = snoozedUntil[name.lowercased()] else { return false }
        return until > now
    }

    public mutating func analyze(
        samples: [ProcessSample],
        battery: BatterySnapshot,
        settings: AppSettings,
        now: Date = Date()
    ) -> AnalysisReport {
        clearExpiredSnoozes(now: now)

        let ignoredSet = Set(settings.ignoredNames.map { $0.lowercased() })
        let watchlistSet = Set(settings.watchlistApps.map { $0.lowercased() })

        // Update consecutive high-CPU streaks.
        var nextStreaks: [ProcessKey: Int] = [:]
        var heavyAlerts: [HeavyProcessAlert] = []

        for s in samples {
            let displayLower = s.displayName.lowercased()
            let nameLower = s.name.lowercased()
            let isIgnored = ignoredSet.contains(displayLower) || ignoredSet.contains(nameLower)
            let snoozed = isSnoozed(name: s.displayName, now: now) || isSnoozed(name: s.name, now: now)

            if !isIgnored && !snoozed && s.cpuPercent >= settings.cpuThresholdPercent {
                let count = (streaks[s.key] ?? 0) + 1
                nextStreaks[s.key] = count
                if count >= max(1, settings.sustainedSampleCount) {
                    heavyAlerts.append(HeavyProcessAlert(sample: s, consecutiveSamples: count))
                }
            }
        }
        streaks = nextStreaks

        // Sort heavy alerts by CPU descending.
        heavyAlerts.sort { $0.sample.cpuPercent > $1.sample.cpuPercent }

        // Detect watchlist apps (grouped by appName/name).
        var watchBuckets: [String: (label: String, items: [ProcessSample])] = [:]
        for s in samples {
            let label = s.appName ?? s.name
            let lower = label.lowercased()
            guard watchlistSet.contains(lower) else { continue }
            guard !isSnoozed(name: label, now: now) else { continue }
            if var existing = watchBuckets[lower] {
                existing.items.append(s)
                watchBuckets[lower] = existing
            } else {
                watchBuckets[lower] = (label: label, items: [s])
            }
        }

        let watchlistMatches: [WatchlistMatch] = watchBuckets.values.map { bucket in
            let totalCPU = bucket.items.reduce(0) { $0 + $1.cpuPercent }
            let totalMem = bucket.items.reduce(0) { $0 &+ $1.residentBytes }
            // Prefer the process with lowest ppid (main app process).
            let rep = bucket.items.min {
                if $0.ppid != $1.ppid { return $0.ppid < $1.ppid }
                return $0.pid < $1.pid
            }!
            return WatchlistMatch(
                appName: bucket.label,
                processCount: bucket.items.count,
                totalCPUPercent: totalCPU,
                totalResidentBytes: totalMem,
                representativePID: rep.pid
            )
        }.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }

        // Detect stale background helpers (built-in Codex/ChatGPT preset).
        let stale: [StaleProcess] = settings.enableCodexStaleRules
            ? detectStaleCodex(samples: samples, settings: settings, now: now)
            : []

        // Top processes for quick visibility (excluding 0.0% noise when possible).
        let top = samples
            .filter { $0.cpuPercent >= 0.5 }
            .sorted { $0.cpuPercent > $1.cpuPercent }
            .prefix(8)

        return AnalysisReport(
            timestamp: now,
            battery: battery,
            heavyAlerts: heavyAlerts,
            staleProcesses: stale,
            watchlistMatches: watchlistMatches,
            topProcesses: Array(top)
        )
    }

    private func detectStaleCodex(
        samples: [ProcessSample],
        settings: AppSettings,
        now: Date
    ) -> [StaleProcess] {
        var found: [StaleProcess] = []

        // Find the newest running ChatGPT main app start time, if any.
        let chatGPTStart: Int64? = samples
            .filter { $0.executablePath.hasSuffix("/ChatGPT.app/Contents/MacOS/ChatGPT") }
            .map(\.startTime)
            .max()

        // 1. Orphaned browser_crashpad_handler processes (ppid == 1) from earlier ChatGPT sessions.
        for s in samples {
            guard s.ppid == 1 else { continue }
            guard s.name == "browser_crashpad_handler"
                    || s.executablePath.hasSuffix("/browser_crashpad_handler") else { continue }
            guard s.executablePath.contains("/ChatGPT.app/") else { continue }

            let isOlderThanActiveApp: Bool
            if let activeStart = chatGPTStart {
                isOlderThanActiveApp = s.startTime < (activeStart - 60)
            } else {
                isOlderThanActiveApp = s.ageSeconds(at: now) > 600
            }

            if isOlderThanActiveApp {
                found.append(StaleProcess(
                    sample: s,
                    reason: .orphanedCodexCrashpad,
                    ageSeconds: s.ageSeconds(at: now)
                ))
            }
        }

        // 2. Idle duplicate Codex plugin MCP servers (e.g. codex-security/mcp/server.mjs).
        //    Always keep the N newest instances and never touch active CPU-consuming ones.
        let mcpCandidates = samples
            .filter { s in
                let cmd = s.commandLine
                return cmd.contains("/.codex/plugins/")
                    && cmd.contains("/mcp/server.mjs")
                    && s.cpuPercent < 0.5
            }
            .sorted { $0.startTime > $1.startTime } // newest first

        let keepCount = max(1, settings.keepNewestMCPCount)
        if mcpCandidates.count > keepCount {
            for s in mcpCandidates.dropFirst(keepCount) {
                let age = s.ageSeconds(at: now)
                if age >= settings.staleMCPMinAgeSeconds {
                    found.append(StaleProcess(
                        sample: s,
                        reason: .idleDuplicateCodexMCP,
                        ageSeconds: age
                    ))
                }
            }
        }

        return found
    }
}
