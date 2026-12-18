import Foundation
import IOKit
import IOKit.pwr_mgt

public struct SleepAssertion: Sendable, Equatable {
    public let pid: pid_t
    public let processName: String
    public let assertionType: String
    public let reason: String

    public init(pid: pid_t, processName: String, assertionType: String, reason: String) {
        self.pid = pid
        self.processName = processName
        self.assertionType = assertionType
        self.reason = reason
    }
}

public struct BrightnessInfo: Sendable, Equatable {
    /// 0...100 normalized user brightness.
    public let percent: Int
    /// Approximate calibrated luminance in nits when reported by Apple Silicon backlight.
    public let nits: Int?

    public init(percent: Int, nits: Int?) {
        self.percent = percent
        self.nits = nits
    }
}

public enum ThermalLevel: String, Sendable, Equatable {
    case nominal = "Nominal"
    case fair = "Fair"
    case serious = "Serious"
    case critical = "Critical"

    public var isElevated: Bool {
        self == .serious || self == .critical
    }
}

/// Read-only, zero-sudo, sub-millisecond system signal readers (IOKit + ProcessInfo).
public enum SystemSignals {
    private static let sleepBlockingTypes: Set<String> = [
        "PreventUserIdleSystemSleep",
        "PreventUserIdleDisplaySleep",
        "PreventSystemSleep",
        "NoIdleSleepAssertion",
        "NoDisplaySleepAssertion",
    ]

    public static func currentThermalLevel() -> ThermalLevel {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .nominal
        }
    }

    /// Reads active macOS power assertions blocking idle sleep (excluding powerd's normal display-on assertion).
    public static func readSleepBlockers() -> [SleepAssertion] {
        var rawRef: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&rawRef) == kIOReturnSuccess,
              let byPID = rawRef?.takeRetainedValue() as? [NSNumber: [[String: Any]]]
        else {
            return []
        }

        var results: [SleepAssertion] = []
        var seen: Set<String> = []

        for (pidNum, assertions) in byPID {
            let pid = pid_t(pidNum.int32Value)
            for item in assertions {
                guard let type = item["AssertType"] as? String,
                      sleepBlockingTypes.contains(type)
                else { continue }

                let procName = (item["Process Name"] as? String) ?? "PID \(pid)"
                let reason = (item["AssertName"] as? String) ?? type

                // Ignore macOS powerd's routine "Prevent sleep while display is on" assertion.
                if procName == "powerd" && reason.localizedCaseInsensitiveContains("while display is on") {
                    continue
                }
                // Ignore WindowServer's internal display tickle if it ever appears here.
                if procName == "WindowServer" && type == "PreventUserIdleDisplaySleep" {
                    continue
                }

                let dedupeKey = "\(pid)|\(type)|\(reason)"
                if seen.insert(dedupeKey).inserted {
                    results.append(SleepAssertion(
                        pid: pid,
                        processName: procName,
                        assertionType: type,
                        reason: reason
                    ))
                }
            }
        }

        return results.sorted { $0.processName.localizedCaseInsensitiveCompare($1.processName) == .orderedAscending }
    }

    /// Reads built-in Apple Silicon display brightness from `AppleARMBacklight` (nil on unsupported/headless Macs).
    public static func readBrightness() -> BrightnessInfo? {
        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleARMBacklight")
        )
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any],
              let params = dict["IODisplayParameters"] as? [String: Any],
              let brightness = params["brightness"] as? [String: Any],
              let value = (brightness["value"] as? NSNumber)?.doubleValue,
              let maxVal = (brightness["max"] as? NSNumber)?.doubleValue,
              maxVal > 0
        else {
            return nil
        }

        let minVal = (brightness["min"] as? NSNumber)?.doubleValue ?? 0
        let span = max(1, maxVal - minVal)
        let pct = max(0, min(100, Int(((value - minVal) / span * 100.0).rounded())))

        var nits: Int?
        if let milliDict = params["BrightnessMilliNits"] as? [String: Any],
           let milli = (milliDict["value"] as? NSNumber)?.doubleValue,
           milli >= 0 {
            nits = Int((milli / 1000.0).rounded())
        }

        return BrightnessInfo(percent: pct, nits: nits)
    }
}
