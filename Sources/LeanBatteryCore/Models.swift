import Foundation

public enum PowerSource: String, Sendable, Equatable, Codable {
    case battery
    case ac
    case unknown
}

public enum MenuBarDisplayMode: String, Sendable, Equatable, Codable, CaseIterable {
    case iconOnly
    case watts
    case percent
    case both

    public var label: String {
        switch self {
        case .iconOnly: return "Icon only"
        case .watts: return "Watts (e.g. 12W)"
        case .percent: return "Percent (e.g. 80%)"
        case .both: return "Percent & Watts (80% · 12W)"
        }
    }
}

public struct BatterySnapshot: Sendable, Equatable {
    public let timestamp: Date
    public let source: PowerSource
    public let chargePercent: Int
    public let isCharging: Bool
    /// Signed battery power in watts (negative = discharging, positive = charging).
    public let batteryWatts: Double?
    /// Total system load in watts (always positive when available from telemetry).
    public let systemLoadWatts: Double?
    /// Minutes remaining (to empty on battery, to full when charging), nil when calculating/unknown.
    public let timeRemainingMinutes: Int?
    public let cycleCount: Int?
    public let maxCapacityPercent: Int?
    public let isLowPowerMode: Bool

    public init(
        timestamp: Date,
        source: PowerSource,
        chargePercent: Int,
        isCharging: Bool,
        batteryWatts: Double?,
        systemLoadWatts: Double?,
        timeRemainingMinutes: Int?,
        cycleCount: Int?,
        maxCapacityPercent: Int?,
        isLowPowerMode: Bool
    ) {
        self.timestamp = timestamp
        self.source = source
        self.chargePercent = chargePercent
        self.isCharging = isCharging
        self.batteryWatts = batteryWatts
        self.systemLoadWatts = systemLoadWatts
        self.timeRemainingMinutes = timeRemainingMinutes
        self.cycleCount = cycleCount
        self.maxCapacityPercent = maxCapacityPercent
        self.isLowPowerMode = isLowPowerMode
    }

    /// Best human-facing discharge/charge wattage magnitude.
    public var displayWatts: Double? {
        if source == .battery {
            if let load = systemLoadWatts, load > 0 { return load }
            if let bw = batteryWatts, bw < 0 { return abs(bw) }
            return nil
        } else if source == .ac {
            if let bw = batteryWatts, abs(bw) > 0.2 { return bw }
            return systemLoadWatts
        }
        return nil
    }

    public var formattedTimeRemaining: String {
        guard let mins = timeRemainingMinutes, mins > 0, mins < 60 * 48 else {
            return "calculating…"
        }
        let h = mins / 60
        let m = mins % 60
        return h > 0 ? String(format: "%d:%02d", h, m) : "\(m)m"
    }
}

public struct ProcessKey: Hashable, Sendable {
    public let pid: pid_t
    public let startTime: Int64

    public init(pid: pid_t, startTime: Int64) {
        self.pid = pid
        self.startTime = startTime
    }
}

public struct ProcessSample: Sendable, Equatable {
    public let pid: pid_t
    public let ppid: pid_t
    /// Process start timestamp in seconds since Unix epoch (used to guard against PID reuse).
    public let startTime: Int64
    public let name: String
    /// If inside a `.app` bundle, its friendly display name (e.g. "GitKraken").
    public let appName: String?
    public let executablePath: String
    public let commandLine: String
    /// Percentage of a single CPU core (e.g. 100.0 = 1 full core), computed from delta between samples.
    public let cpuPercent: Double
    /// Resident memory in bytes.
    public let residentBytes: UInt64

    public init(
        pid: pid_t,
        ppid: pid_t,
        startTime: Int64,
        name: String,
        appName: String? = nil,
        executablePath: String,
        commandLine: String = "",
        cpuPercent: Double,
        residentBytes: UInt64
    ) {
        self.pid = pid
        self.ppid = ppid
        self.startTime = startTime
        self.name = name
        self.appName = appName
        self.executablePath = executablePath
        self.commandLine = commandLine
        self.cpuPercent = cpuPercent
        self.residentBytes = residentBytes
    }

    public var key: ProcessKey { ProcessKey(pid: pid, startTime: startTime) }
    public var displayName: String { appName ?? name }
    public var memoryMB: Double { Double(residentBytes) / (1024.0 * 1024.0) }

    public func ageSeconds(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince1970 - TimeInterval(startTime))
    }
}

public struct HeavyProcessAlert: Sendable, Equatable {
    public let sample: ProcessSample
    public let consecutiveSamples: Int

    public init(sample: ProcessSample, consecutiveSamples: Int) {
        self.sample = sample
        self.consecutiveSamples = consecutiveSamples
    }
}

public enum StaleReason: Hashable, Sendable, Equatable {
    case orphanedCrashpad(tool: String)
    case idleDuplicateMCP(tool: String)
    case forgottenDevServer(kind: String)
    case customRule(name: String)

    public var label: String {
        switch self {
        case .orphanedCrashpad(let tool): return "Orphaned \(tool) crashpad"
        case .idleDuplicateMCP(let tool): return "Idle duplicate \(tool) MCP"
        case .forgottenDevServer(let kind): return "Idle \(kind) dev server"
        case .customRule(let name): return name
        }
    }
}

public struct StaleProcess: Sendable, Equatable {
    public let sample: ProcessSample
    public let reason: StaleReason
    public let ageSeconds: TimeInterval

    public init(sample: ProcessSample, reason: StaleReason, ageSeconds: TimeInterval) {
        self.sample = sample
        self.reason = reason
        self.ageSeconds = ageSeconds
    }
}

public struct WatchlistMatch: Sendable, Equatable {
    public let appName: String
    public let processCount: Int
    public let totalCPUPercent: Double
    public let totalResidentBytes: UInt64
    public let representativePID: pid_t

    public init(
        appName: String,
        processCount: Int,
        totalCPUPercent: Double,
        totalResidentBytes: UInt64,
        representativePID: pid_t
    ) {
        self.appName = appName
        self.processCount = processCount
        self.totalCPUPercent = totalCPUPercent
        self.totalResidentBytes = totalResidentBytes
        self.representativePID = representativePID
    }

    public var totalMemoryMB: Double { Double(totalResidentBytes) / (1024.0 * 1024.0) }
}

public struct DuplicateRuntimeWarning: Sendable, Equatable {
    public let runtimes: [WatchlistMatch]

    public init(runtimes: [WatchlistMatch]) {
        self.runtimes = runtimes
    }

    public var summary: String {
        runtimes.map(\.appName).joined(separator: " + ")
    }
}

public struct AnalysisReport: Sendable, Equatable {
    public let timestamp: Date
    public let battery: BatterySnapshot
    public let heavyAlerts: [HeavyProcessAlert]
    public let staleProcesses: [StaleProcess]
    public let watchlistMatches: [WatchlistMatch]
    public let topProcesses: [ProcessSample]
    public let sleepAssertions: [SleepAssertion]
    public let duplicateRuntimes: DuplicateRuntimeWarning?
    public let brightness: BrightnessInfo?
    public let isHighBrightness: Bool
    public let thermalLevel: ThermalLevel
    public let isThermalElevated: Bool

    public init(
        timestamp: Date,
        battery: BatterySnapshot,
        heavyAlerts: [HeavyProcessAlert],
        staleProcesses: [StaleProcess],
        watchlistMatches: [WatchlistMatch],
        topProcesses: [ProcessSample],
        sleepAssertions: [SleepAssertion] = [],
        duplicateRuntimes: DuplicateRuntimeWarning? = nil,
        brightness: BrightnessInfo? = nil,
        isHighBrightness: Bool = false,
        thermalLevel: ThermalLevel = .nominal,
        isThermalElevated: Bool = false
    ) {
        self.timestamp = timestamp
        self.battery = battery
        self.heavyAlerts = heavyAlerts
        self.staleProcesses = staleProcesses
        self.watchlistMatches = watchlistMatches
        self.topProcesses = topProcesses
        self.sleepAssertions = sleepAssertions
        self.duplicateRuntimes = duplicateRuntimes
        self.brightness = brightness
        self.isHighBrightness = isHighBrightness
        self.thermalLevel = thermalLevel
        self.isThermalElevated = isThermalElevated
    }

    public var staleGroups: [(reason: StaleReason, items: [StaleProcess])] {
        let grouped = Dictionary(grouping: staleProcesses, by: \.reason)
        return grouped
            .map { (reason: $0.key, items: $0.value.sorted { $0.ageSeconds > $1.ageSeconds }) }
            .sorted { $0.reason.label < $1.reason.label }
    }

    public var totalAlertCount: Int {
        heavyAlerts.count
            + watchlistMatches.count
            + (staleProcesses.isEmpty ? 0 : 1)
            + (duplicateRuntimes == nil ? 0 : 1)
            + sleepAssertions.count
            + (isThermalElevated ? 1 : 0)
    }

    public var canQuickSaveBattery: Bool {
        !watchlistMatches.isEmpty || !staleProcesses.isEmpty
    }

    public var totalStaleMemoryMB: Double {
        staleProcesses.reduce(0) { $0 + $1.sample.memoryMB }
    }
}

public struct AppSettings: Sendable, Equatable, Codable {
    public var pollIntervalSeconds: Int
    public var cpuThresholdPercent: Double
    public var sustainedSampleCount: Int
    public var enableAIToolStaleRules: Bool
    public var enableDevServerStaleRules: Bool
    public var staleMCPMinAgeSeconds: TimeInterval
    public var staleDevServerMinAgeSeconds: TimeInterval
    public var keepNewestMCPCount: Int
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var notifyOnBatterySwitch: Bool
    public var warnDuplicateRuntimes: Bool
    public var warnSleepBlockers: Bool
    public var warnHighBrightness: Bool
    public var highBrightnessNitsThreshold: Int
    public var highBrightnessPercentThreshold: Int
    public var warnThermalPressure: Bool
    public var watchlistApps: [String]
    public var ignoredNames: [String]

    public static let defaultWatchlist = [
        "Docker Desktop",
        "GitKraken",
        "Mac Performance Monitor",
    ]

    public static let defaultIgnored = [
        "LeanBattery",
        "Finder",
        "Dock",
        "WindowServer",
        "SystemUIServer",
        "ControlCenter",
    ]

    public static let `default` = AppSettings(
        pollIntervalSeconds: 30,
        cpuThresholdPercent: 15.0,
        sustainedSampleCount: 3,
        enableAIToolStaleRules: true,
        enableDevServerStaleRules: true,
        staleMCPMinAgeSeconds: 2 * 3600,
        staleDevServerMinAgeSeconds: 2 * 3600,
        keepNewestMCPCount: 2,
        menuBarDisplayMode: .watts,
        notifyOnBatterySwitch: true,
        warnDuplicateRuntimes: true,
        warnSleepBlockers: true,
        warnHighBrightness: true,
        highBrightnessNitsThreshold: 350,
        highBrightnessPercentThreshold: 75,
        warnThermalPressure: true,
        watchlistApps: defaultWatchlist,
        ignoredNames: defaultIgnored
    )

    public init(
        pollIntervalSeconds: Int,
        cpuThresholdPercent: Double,
        sustainedSampleCount: Int,
        enableAIToolStaleRules: Bool,
        enableDevServerStaleRules: Bool,
        staleMCPMinAgeSeconds: TimeInterval,
        staleDevServerMinAgeSeconds: TimeInterval,
        keepNewestMCPCount: Int,
        menuBarDisplayMode: MenuBarDisplayMode,
        notifyOnBatterySwitch: Bool,
        warnDuplicateRuntimes: Bool,
        warnSleepBlockers: Bool,
        warnHighBrightness: Bool,
        highBrightnessNitsThreshold: Int,
        highBrightnessPercentThreshold: Int,
        warnThermalPressure: Bool,
        watchlistApps: [String],
        ignoredNames: [String]
    ) {
        self.pollIntervalSeconds = pollIntervalSeconds
        self.cpuThresholdPercent = cpuThresholdPercent
        self.sustainedSampleCount = sustainedSampleCount
        self.enableAIToolStaleRules = enableAIToolStaleRules
        self.enableDevServerStaleRules = enableDevServerStaleRules
        self.staleMCPMinAgeSeconds = staleMCPMinAgeSeconds
        self.staleDevServerMinAgeSeconds = staleDevServerMinAgeSeconds
        self.keepNewestMCPCount = keepNewestMCPCount
        self.menuBarDisplayMode = menuBarDisplayMode
        self.notifyOnBatterySwitch = notifyOnBatterySwitch
        self.warnDuplicateRuntimes = warnDuplicateRuntimes
        self.warnSleepBlockers = warnSleepBlockers
        self.warnHighBrightness = warnHighBrightness
        self.highBrightnessNitsThreshold = highBrightnessNitsThreshold
        self.highBrightnessPercentThreshold = highBrightnessPercentThreshold
        self.warnThermalPressure = warnThermalPressure
        self.watchlistApps = watchlistApps
        self.ignoredNames = ignoredNames
    }

    // Backward-compatible decoder for v0.1.0 settings.
    private enum CodingKeys: String, CodingKey {
        case pollIntervalSeconds, cpuThresholdPercent, sustainedSampleCount
        case enableAIToolStaleRules, enableCodexStaleRules, enableDevServerStaleRules
        case staleMCPMinAgeSeconds, staleDevServerMinAgeSeconds, keepNewestMCPCount
        case menuBarDisplayMode, showWattsInMenuBar
        case notifyOnBatterySwitch, warnDuplicateRuntimes, warnSleepBlockers
        case warnHighBrightness, highBrightnessNitsThreshold, highBrightnessPercentThreshold
        case warnThermalPressure, watchlistApps, ignoredNames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings.default
        pollIntervalSeconds = try c.decodeIfPresent(Int.self, forKey: .pollIntervalSeconds) ?? d.pollIntervalSeconds
        cpuThresholdPercent = try c.decodeIfPresent(Double.self, forKey: .cpuThresholdPercent) ?? d.cpuThresholdPercent
        sustainedSampleCount = try c.decodeIfPresent(Int.self, forKey: .sustainedSampleCount) ?? d.sustainedSampleCount
        if let v = try c.decodeIfPresent(Bool.self, forKey: .enableAIToolStaleRules) {
            enableAIToolStaleRules = v
        } else if let legacy = try c.decodeIfPresent(Bool.self, forKey: .enableCodexStaleRules) {
            enableAIToolStaleRules = legacy
        } else {
            enableAIToolStaleRules = d.enableAIToolStaleRules
        }
        enableDevServerStaleRules = try c.decodeIfPresent(Bool.self, forKey: .enableDevServerStaleRules) ?? d.enableDevServerStaleRules
        staleMCPMinAgeSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .staleMCPMinAgeSeconds) ?? d.staleMCPMinAgeSeconds
        staleDevServerMinAgeSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .staleDevServerMinAgeSeconds) ?? d.staleDevServerMinAgeSeconds
        keepNewestMCPCount = try c.decodeIfPresent(Int.self, forKey: .keepNewestMCPCount) ?? d.keepNewestMCPCount
        if let mode = try c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode) {
            menuBarDisplayMode = mode
        } else if let legacyShow = try c.decodeIfPresent(Bool.self, forKey: .showWattsInMenuBar) {
            menuBarDisplayMode = legacyShow ? .watts : .iconOnly
        } else {
            menuBarDisplayMode = d.menuBarDisplayMode
        }
        notifyOnBatterySwitch = try c.decodeIfPresent(Bool.self, forKey: .notifyOnBatterySwitch) ?? d.notifyOnBatterySwitch
        warnDuplicateRuntimes = try c.decodeIfPresent(Bool.self, forKey: .warnDuplicateRuntimes) ?? d.warnDuplicateRuntimes
        warnSleepBlockers = try c.decodeIfPresent(Bool.self, forKey: .warnSleepBlockers) ?? d.warnSleepBlockers
        warnHighBrightness = try c.decodeIfPresent(Bool.self, forKey: .warnHighBrightness) ?? d.warnHighBrightness
        highBrightnessNitsThreshold = try c.decodeIfPresent(Int.self, forKey: .highBrightnessNitsThreshold) ?? d.highBrightnessNitsThreshold
        highBrightnessPercentThreshold = try c.decodeIfPresent(Int.self, forKey: .highBrightnessPercentThreshold) ?? d.highBrightnessPercentThreshold
        warnThermalPressure = try c.decodeIfPresent(Bool.self, forKey: .warnThermalPressure) ?? d.warnThermalPressure
        watchlistApps = try c.decodeIfPresent([String].self, forKey: .watchlistApps) ?? d.watchlistApps
        ignoredNames = try c.decodeIfPresent([String].self, forKey: .ignoredNames) ?? d.ignoredNames
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pollIntervalSeconds, forKey: .pollIntervalSeconds)
        try c.encode(cpuThresholdPercent, forKey: .cpuThresholdPercent)
        try c.encode(sustainedSampleCount, forKey: .sustainedSampleCount)
        try c.encode(enableAIToolStaleRules, forKey: .enableAIToolStaleRules)
        try c.encode(enableDevServerStaleRules, forKey: .enableDevServerStaleRules)
        try c.encode(staleMCPMinAgeSeconds, forKey: .staleMCPMinAgeSeconds)
        try c.encode(staleDevServerMinAgeSeconds, forKey: .staleDevServerMinAgeSeconds)
        try c.encode(keepNewestMCPCount, forKey: .keepNewestMCPCount)
        try c.encode(menuBarDisplayMode, forKey: .menuBarDisplayMode)
        try c.encode(notifyOnBatterySwitch, forKey: .notifyOnBatterySwitch)
        try c.encode(warnDuplicateRuntimes, forKey: .warnDuplicateRuntimes)
        try c.encode(warnSleepBlockers, forKey: .warnSleepBlockers)
        try c.encode(warnHighBrightness, forKey: .warnHighBrightness)
        try c.encode(highBrightnessNitsThreshold, forKey: .highBrightnessNitsThreshold)
        try c.encode(highBrightnessPercentThreshold, forKey: .highBrightnessPercentThreshold)
        try c.encode(warnThermalPressure, forKey: .warnThermalPressure)
        try c.encode(watchlistApps, forKey: .watchlistApps)
        try c.encode(ignoredNames, forKey: .ignoredNames)
    }
}

public enum Formatting {
    public static func memory(bytes: UInt64) -> String {
        let mb = Double(bytes) / (1024.0 * 1024.0)
        if mb >= 1024.0 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }

    public static func age(seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
    }

    public static func watts(_ value: Double) -> String {
        String(format: "%.1f W", abs(value))
    }

    public static func cpu(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }
}
