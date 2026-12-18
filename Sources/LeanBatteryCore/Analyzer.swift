import Foundation

/// Pure, deterministic analyzer that identifies sustained-high CPU processes,
/// battery-watchlist apps, duplicate container runtimes, sleep blockers,
/// brightness/thermal nudges, and stale background helpers.
public struct ProcessAnalyzer: Sendable {
    private static let containerRuntimes: Set<String> = [
        "docker desktop",
        "orbstack",
        "colima",
        "rancher desktop",
        "podman desktop",
    ]

    private struct AIToolSpec {
        let label: String
        let bundleMarker: String
        let mainBinarySuffix: String
    }

    private static let aiTools: [AIToolSpec] = [
        AIToolSpec(label: "Codex", bundleMarker: "/ChatGPT.app/", mainBinarySuffix: "/ChatGPT.app/Contents/MacOS/ChatGPT"),
        AIToolSpec(label: "Claude", bundleMarker: "/Claude.app/", mainBinarySuffix: "/Claude.app/Contents/MacOS/Claude"),
        AIToolSpec(label: "Cursor", bundleMarker: "/Cursor.app/", mainBinarySuffix: "/Cursor.app/Contents/MacOS/Cursor"),
        AIToolSpec(label: "VS Code", bundleMarker: "/Visual Studio Code.app/", mainBinarySuffix: "/Visual Studio Code.app/Contents/MacOS/Electron"),
        AIToolSpec(label: "Antigravity", bundleMarker: "/Antigravity.app/", mainBinarySuffix: "/Antigravity.app/Contents/MacOS/Electron"),
    ]

    private static let devServerPatterns: [(kind: String, needle: String)] = [
        ("Vite", "vite"),
        ("Next.js", "next dev"),
        ("Next.js", "next-server"),
        ("Webpack", "webpack serve"),
        ("Webpack", "webpack-dev-server"),
        ("Nuxt", "nuxt dev"),
        ("Astro", "astro dev"),
        ("Remix", "remix vite:dev"),
        ("Nodemon", "nodemon"),
        ("TypeScript", "tsc --watch"),
    ]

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
        sleepAssertions: [SleepAssertion] = [],
        brightness: BrightnessInfo? = nil,
        thermalLevel: ThermalLevel = .nominal,
        customRules: [CustomStaleRule] = [],
        now: Date = Date()
    ) -> AnalysisReport {
        clearExpiredSnoozes(now: now)

        let ignoredSet = Set(settings.ignoredNames.map { $0.lowercased() })
        let watchlistSet = Set(settings.watchlistApps.map { $0.lowercased() })

        // 1. Sustained high-CPU streaks.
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
        heavyAlerts.sort { $0.sample.cpuPercent > $1.sample.cpuPercent }

        // 2. Watchlist apps (grouped by appName/name).
        let watchlistMatches = groupApps(matching: watchlistSet, in: samples, now: now, respectSnooze: true)

        // 3. Duplicate container runtimes (e.g. Docker Desktop + OrbStack).
        let duplicateRuntimes: DuplicateRuntimeWarning?
        if settings.warnDuplicateRuntimes && !isSnoozed(name: "duplicate-runtimes", now: now) {
            let running = groupApps(matching: Self.containerRuntimes, in: samples, now: now, respectSnooze: false)
            duplicateRuntimes = running.count >= 2 ? DuplicateRuntimeWarning(runtimes: running) : nil
        } else {
            duplicateRuntimes = nil
        }

        // 4. Stale background helpers (AI tools + forgotten dev servers + custom JSON rules).
        var stale: [StaleProcess] = []
        var flaggedPIDs: Set<pid_t> = []

        func appendStale(_ items: [StaleProcess]) {
            for item in items {
                if flaggedPIDs.insert(item.sample.pid).inserted {
                    stale.append(item)
                }
            }
        }

        if settings.enableAIToolStaleRules {
            appendStale(detectStaleAITools(samples: samples, settings: settings, now: now))
        }
        if settings.enableDevServerStaleRules {
            appendStale(detectForgottenDevServers(samples: samples, settings: settings, now: now))
        }
        if !customRules.isEmpty {
            appendStale(detectCustomRules(samples: samples, rules: customRules, now: now))
        }

        // 5. Sleep assertions (filtered by snooze/ignore and settings).
        let activeAssertions: [SleepAssertion]
        if settings.warnSleepBlockers {
            activeAssertions = sleepAssertions.filter { a in
                let lower = a.processName.lowercased()
                return !ignoredSet.contains(lower) && !isSnoozed(name: a.processName, now: now)
            }
        } else {
            activeAssertions = []
        }

        // 6. Brightness & thermal nudges.
        let isHighBrightness: Bool
        if settings.warnHighBrightness, let b = brightness {
            let overPct = b.percent >= settings.highBrightnessPercentThreshold
            let overNits = (b.nits ?? 0) >= settings.highBrightnessNitsThreshold
            isHighBrightness = overPct || overNits
        } else {
            isHighBrightness = false
        }

        let isThermalElevated = settings.warnThermalPressure && thermalLevel.isElevated

        // 7. Top processes for quick visibility.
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
            topProcesses: Array(top),
            sleepAssertions: activeAssertions,
            duplicateRuntimes: duplicateRuntimes,
            brightness: brightness,
            isHighBrightness: isHighBrightness,
            thermalLevel: thermalLevel,
            isThermalElevated: isThermalElevated
        )
    }

    private func groupApps(
        matching targets: Set<String>,
        in samples: [ProcessSample],
        now: Date,
        respectSnooze: Bool
    ) -> [WatchlistMatch] {
        var buckets: [String: (label: String, items: [ProcessSample])] = [:]
        for s in samples {
            let label = s.appName ?? s.name
            let lower = label.lowercased()
            guard targets.contains(lower) else { continue }
            if respectSnooze && isSnoozed(name: label, now: now) { continue }
            if var existing = buckets[lower] {
                existing.items.append(s)
                buckets[lower] = existing
            } else {
                buckets[lower] = (label: label, items: [s])
            }
        }

        return buckets.values.map { bucket in
            let totalCPU = bucket.items.reduce(0) { $0 + $1.cpuPercent }
            let totalMem = bucket.items.reduce(0) { $0 &+ $1.residentBytes }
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
    }

    private func detectStaleAITools(
        samples: [ProcessSample],
        settings: AppSettings,
        now: Date
    ) -> [StaleProcess] {
        var found: [StaleProcess] = []

        // 1. Orphaned crashpad handlers (ppid == 1) across supported AI apps.
        for tool in Self.aiTools {
            let activeStart: Int64? = samples
                .filter { $0.executablePath.hasSuffix(tool.mainBinarySuffix) }
                .map(\.startTime)
                .max()

            for s in samples {
                guard s.ppid == 1 else { continue }
                guard s.name.hasSuffix("crashpad_handler")
                        || s.executablePath.hasSuffix("crashpad_handler") else { continue }
                guard s.executablePath.contains(tool.bundleMarker) else { continue }

                let isOlder: Bool
                if let start = activeStart {
                    isOlder = s.startTime < (start - 60)
                } else {
                    isOlder = s.ageSeconds(at: now) > 600
                }
                if isOlder {
                    found.append(StaleProcess(
                        sample: s,
                        reason: .orphanedCrashpad(tool: tool.label),
                        ageSeconds: s.ageSeconds(at: now)
                    ))
                }
            }
        }

        // 2. Idle duplicate MCP server processes, grouped by tool & normalized script key.
        var mcpBuckets: [String: (tool: String, items: [ProcessSample])] = [:]
        for s in samples {
            guard s.cpuPercent < 0.5 else { continue }
            let cmd = s.commandLine
            guard !cmd.isEmpty else { continue }

            guard let (tool, bucketKey) = Self.classifyMCP(commandLine: cmd) else { continue }
            let key = "\(tool)|\(bucketKey)"
            if var existing = mcpBuckets[key] {
                existing.items.append(s)
                mcpBuckets[key] = existing
            } else {
                mcpBuckets[key] = (tool: tool, items: [s])
            }
        }

        let keepCount = max(1, settings.keepNewestMCPCount)
        for bucket in mcpBuckets.values {
            let sorted = bucket.items.sorted { $0.startTime > $1.startTime } // newest first
            guard sorted.count > keepCount else { continue }
            for s in sorted.dropFirst(keepCount) {
                let age = s.ageSeconds(at: now)
                if age >= settings.staleMCPMinAgeSeconds {
                    found.append(StaleProcess(
                        sample: s,
                        reason: .idleDuplicateMCP(tool: bucket.tool),
                        ageSeconds: age
                    ))
                }
            }
        }

        return found
    }

    private static func classifyMCP(commandLine: String) -> (tool: String, scriptKey: String)? {
        let lower = commandLine.lowercased()
        let isMCP = lower.contains("/mcp/server.") || lower.contains("mcp-server") || lower.contains("modelcontextprotocol")
        guard isMCP else { return nil }

        let tool: String
        if lower.contains("/.codex/") { tool = "Codex" }
        else if lower.contains("/.claude/") { tool = "Claude" }
        else if lower.contains("/.cursor/") { tool = "Cursor" }
        else if lower.contains("/.gemini/antigravity/") { tool = "Antigravity" }
        else { tool = "AI" }

        // Extract script path token as bucket key so different MCP servers aren't merged together.
        let tokens = commandLine.split(separator: " ")
        let script = tokens.first(where: { tok in
            let t = tok.lowercased()
            return t.contains("mcp") && (t.hasSuffix(".js") || t.hasSuffix(".mjs") || t.hasSuffix(".cjs") || t.hasSuffix(".ts") || t.contains("mcp-server"))
        }).map(String.init) ?? commandLine

        return (tool, script)
    }

    private func detectForgottenDevServers(
        samples: [ProcessSample],
        settings: AppSettings,
        now: Date
    ) -> [StaleProcess] {
        var found: [StaleProcess] = []
        let runtimes: Set<String> = ["node", "bun", "deno"]

        for s in samples {
            guard runtimes.contains(s.name) else { continue }
            guard s.cpuPercent < 0.5 else { continue }
            let age = s.ageSeconds(at: now)
            guard age >= settings.staleDevServerMinAgeSeconds else { continue }

            let cmdLower = s.commandLine.lowercased()
            guard !cmdLower.isEmpty else { continue }

            for (kind, needle) in Self.devServerPatterns {
                if cmdLower.contains(needle) {
                    // For "vite", avoid false positives on unrelated paths unless it's a CLI invocation.
                    if needle == "vite" && !(cmdLower.contains("/vite") || cmdLower.contains(" vite") || cmdLower.contains("vite.js")) {
                        continue
                    }
                    found.append(StaleProcess(
                        sample: s,
                        reason: .forgottenDevServer(kind: kind),
                        ageSeconds: age
                    ))
                    break
                }
            }
        }
        return found
    }

    private func detectCustomRules(
        samples: [ProcessSample],
        rules: [CustomStaleRule],
        now: Date
    ) -> [StaleProcess] {
        var found: [StaleProcess] = []

        for rule in rules {
            // Require at least one matcher to avoid accidental match-all rules.
            let hasMatcher = (rule.nameEquals?.isEmpty == false)
                || (rule.pathContains?.isEmpty == false)
                || (rule.commandContains?.isEmpty == false)
            guard hasMatcher else { continue }

            let matches = samples.filter { s in
                if rule.requireOrphan && s.ppid != 1 { return false }
                if s.cpuPercent > rule.maxCPUPercent { return false }
                if let ne = rule.nameEquals, !ne.isEmpty, s.name != ne { return false }
                if let pc = rule.pathContains, !pc.isEmpty, !s.executablePath.contains(pc) { return false }
                if let cc = rule.commandContains, !cc.isEmpty, !s.commandLine.contains(cc) { return false }
                return true
            }.sorted { $0.startTime > $1.startTime }

            let keep = max(0, rule.keepNewest)
            guard matches.count > keep else { continue }
            let minAge = TimeInterval(max(0, rule.minAgeMinutes) * 60)

            for s in matches.dropFirst(keep) {
                let age = s.ageSeconds(at: now)
                if age >= minAge {
                    found.append(StaleProcess(
                        sample: s,
                        reason: .customRule(name: rule.name),
                        ageSeconds: age
                    ))
                }
            }
        }

        return found
    }
}
