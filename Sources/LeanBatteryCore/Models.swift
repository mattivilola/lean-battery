import Foundation

public enum PowerSource: String, Sendable, Equatable, Codable {
    case battery
    case ac
    case unknown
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

public enum StaleReason: String, Sendable, Equatable {
    case orphanedCodexCrashpad = "Orphaned Codex crashpad"
    case idleDuplicateCodexMCP = "Idle duplicate Codex MCP"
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

public struct AnalysisReport: Sendable, Equatable {
    public let timestamp: Date
    public let battery: BatterySnapshot
    public let heavyAlerts: [HeavyProcessAlert]
    public let staleProcesses: [StaleProcess]
    public let watchlistMatches: [WatchlistMatch]
    public let topProcesses: [ProcessSample]

    public init(
        timestamp: Date,
        battery: BatterySnapshot,
        heavyAlerts: [HeavyProcessAlert],
        staleProcesses: [StaleProcess],
        watchlistMatches: [WatchlistMatch],
        topProcesses: [ProcessSample]
    ) {
        self.timestamp = timestamp
        self.battery = battery
        self.heavyAlerts = heavyAlerts
        self.staleProcesses = staleProcesses
        self.watchlistMatches = watchlistMatches
        self.topProcesses = topProcesses
    }

    public var staleGroups: [(reason: StaleReason, items: [StaleProcess])] {
        let grouped = Dictionary(grouping: staleProcesses, by: \.reason)
        return grouped
            .map { (reason: $0.key, items: $0.value.sorted { $0.ageSeconds > $1.ageSeconds }) }
            .sorted { $0.reason.rawValue < $1.reason.rawValue }
    }

    public var totalAlertCount: Int {
        heavyAlerts.count + watchlistMatches.count + (staleProcesses.isEmpty ? 0 : 1)
    }

    public var totalStaleMemoryMB: Double {
        staleProcesses.reduce(0) { $0 + $1.sample.memoryMB }
    }
}

public struct AppSettings: Sendable, Equatable, Codable {
    public var pollIntervalSeconds: Int
    public var cpuThresholdPercent: Double
    public var sustainedSampleCount: Int
    public var enableCodexStaleRules: Bool
    public var staleMCPMinAgeSeconds: TimeInterval
    public var keepNewestMCPCount: Int
    public var showWattsInMenuBar: Bool
    public var notifyOnBatterySwitch: Bool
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
        enableCodexStaleRules: true,
        staleMCPMinAgeSeconds: 2 * 3600,
        keepNewestMCPCount: 2,
        showWattsInMenuBar: true,
        notifyOnBatterySwitch: true,
        watchlistApps: defaultWatchlist,
        ignoredNames: defaultIgnored
    )

    public init(
        pollIntervalSeconds: Int,
        cpuThresholdPercent: Double,
        sustainedSampleCount: Int,
        enableCodexStaleRules: Bool,
        staleMCPMinAgeSeconds: TimeInterval,
        keepNewestMCPCount: Int,
        showWattsInMenuBar: Bool,
        notifyOnBatterySwitch: Bool,
        watchlistApps: [String],
        ignoredNames: [String]
    ) {
        self.pollIntervalSeconds = pollIntervalSeconds
        self.cpuThresholdPercent = cpuThresholdPercent
        self.sustainedSampleCount = sustainedSampleCount
        self.enableCodexStaleRules = enableCodexStaleRules
        self.staleMCPMinAgeSeconds = staleMCPMinAgeSeconds
        self.keepNewestMCPCount = keepNewestMCPCount
        self.showWattsInMenuBar = showWattsInMenuBar
        self.notifyOnBatterySwitch = notifyOnBatterySwitch
        self.watchlistApps = watchlistApps
        self.ignoredNames = ignoredNames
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
