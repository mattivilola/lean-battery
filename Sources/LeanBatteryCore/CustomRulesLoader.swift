import Foundation

public struct CustomStaleRule: Sendable, Equatable, Codable {
    public var name: String
    public var nameEquals: String?
    public var pathContains: String?
    public var commandContains: String?
    public var minAgeMinutes: Int
    public var maxCPUPercent: Double
    public var keepNewest: Int
    public var requireOrphan: Bool

    public init(
        name: String,
        nameEquals: String? = nil,
        pathContains: String? = nil,
        commandContains: String? = nil,
        minAgeMinutes: Int = 120,
        maxCPUPercent: Double = 0.5,
        keepNewest: Int = 0,
        requireOrphan: Bool = false
    ) {
        self.name = name
        self.nameEquals = nameEquals
        self.pathContains = pathContains
        self.commandContains = commandContains
        self.minAgeMinutes = minAgeMinutes
        self.maxCPUPercent = maxCPUPercent
        self.keepNewest = keepNewest
        self.requireOrphan = requireOrphan
    }
}

public struct CustomRulesConfig: Sendable, Equatable, Codable {
    public var rules: [CustomStaleRule]

    public init(rules: [CustomStaleRule]) {
        self.rules = rules
    }
}

/// Loads optional user-defined stale-process rules from `~/.config/leanbattery/rules.json`.
/// Cached by file modification date so scans incur zero JSON parsing overhead when unchanged.
public final class CustomRulesLoader: @unchecked Sendable {
    public static let defaultURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/leanbattery/rules.json")
    }()

    public static let templateJSON = """
    {
      "rules": [
        {
          "name": "Example: idle local storybook",
          "commandContains": "storybook dev",
          "minAgeMinutes": 180,
          "maxCPUPercent": 0.5,
          "keepNewest": 0,
          "requireOrphan": false
        }
      ]
    }
    """

    private let url: URL
    private let lock = NSLock()
    private var cachedModDate: Date?
    private var cachedRules: [CustomStaleRule] = []

    public init(url: URL = CustomRulesLoader.defaultURL) {
        self.url = url
    }

    public func loadRules() -> [CustomStaleRule] {
        lock.lock()
        defer { lock.unlock() }

        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modDate = attrs[.modificationDate] as? Date
        else {
            cachedModDate = nil
            cachedRules = []
            return []
        }

        if cachedModDate == modDate {
            return cachedRules
        }

        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CustomRulesConfig.self, from: data)
        else {
            cachedModDate = modDate
            cachedRules = []
            return []
        }

        cachedModDate = modDate
        cachedRules = decoded.rules
        return cachedRules
    }

    public static func ensureTemplateExists(at url: URL = defaultURL) throws -> URL {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try templateJSON.write(to: url, atomically: true, encoding: .utf8)
        }
        return url
    }
}
