import Foundation
import IOKit
import IOKit.ps

public enum BatteryReader {
    public static func currentPowerSource() -> PowerSource {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        else {
            return .unknown
        }
        if type == kIOPSBatteryPowerValue { return .battery }
        if type == kIOPSACPowerValue { return .ac }
        return .unknown
    }

    public static func read(now: Date = Date()) -> BatterySnapshot {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let fallbackSource = currentPowerSource()

        let service = IOServiceGetMatchingService(
            kIOMainPortDefault,
            IOServiceMatching("AppleSmartBattery")
        )
        guard service != IO_OBJECT_NULL else {
            return BatterySnapshot(
                timestamp: now,
                source: fallbackSource,
                chargePercent: 100,
                isCharging: false,
                batteryWatts: nil,
                systemLoadWatts: nil,
                timeRemainingMinutes: nil,
                cycleCount: nil,
                maxCapacityPercent: nil,
                isLowPowerMode: lowPower
            )
        }
        defer { IOObjectRelease(service) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsRef?.takeRetainedValue() as? [String: Any]
        else {
            return BatterySnapshot(
                timestamp: now,
                source: fallbackSource,
                chargePercent: 0,
                isCharging: false,
                batteryWatts: nil,
                systemLoadWatts: nil,
                timeRemainingMinutes: nil,
                cycleCount: nil,
                maxCapacityPercent: nil,
                isLowPowerMode: lowPower
            )
        }

        let externalConnected = (dict["ExternalConnected"] as? Bool) ?? (fallbackSource == .ac)
        let isCharging = (dict["IsCharging"] as? Bool) ?? false
        let source: PowerSource = externalConnected ? .ac : .battery

        let currentCapacity = (dict["CurrentCapacity"] as? Int) ?? 0
        let voltageMV = (dict["Voltage"] as? Int64) ?? 0
        let instantAmpMA = signedInt64(dict["InstantAmperage"])

        var batteryWatts: Double?
        if voltageMV > 0, let amp = instantAmpMA {
            batteryWatts = Double(voltageMV) * Double(amp) / 1_000_000.0
        }

        var systemLoadWatts: Double?
        if let telemetry = dict["PowerTelemetryData"] as? [String: Any],
           let loadMW = (telemetry["SystemLoad"] as? NSNumber)?.int64Value,
           loadMW > 0 {
            systemLoadWatts = Double(loadMW) / 1000.0
        }

        let rawRemaining: Int?
        if isCharging {
            rawRemaining = dict["AvgTimeToFull"] as? Int
        } else {
            rawRemaining = (dict["AvgTimeToEmpty"] as? Int) ?? (dict["TimeRemaining"] as? Int)
        }
        let timeRemaining: Int?
        if let r = rawRemaining, r > 0, r < 65535 {
            timeRemaining = r
        } else {
            timeRemaining = nil
        }

        let cycleCount = dict["CycleCount"] as? Int

        var maxCapacityPercent: Int?
        let batteryData = dict["BatteryData"] as? [String: Any]
        let design = (dict["DesignCapacity"] as? NSNumber)?.doubleValue
            ?? (batteryData?["DesignCapacity"] as? NSNumber)?.doubleValue
        let nominalOrRaw = (dict["NominalChargeCapacity"] as? NSNumber)?.doubleValue
            ?? (batteryData?["NominalChargeCapacity"] as? NSNumber)?.doubleValue
            ?? (batteryData?["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
            ?? (dict["AppleRawMaxCapacity"] as? NSNumber)?.doubleValue
        if let rawMax = nominalOrRaw, let design, design > 0 {
            maxCapacityPercent = min(100, Int((rawMax / design * 100.0).rounded()))
        }

        return BatterySnapshot(
            timestamp: now,
            source: source,
            chargePercent: currentCapacity,
            isCharging: isCharging,
            batteryWatts: batteryWatts,
            systemLoadWatts: systemLoadWatts,
            timeRemainingMinutes: timeRemaining,
            cycleCount: cycleCount,
            maxCapacityPercent: maxCapacityPercent,
            isLowPowerMode: lowPower
        )
    }

    private static func signedInt64(_ raw: Any?) -> Int64? {
        guard let num = raw as? NSNumber else { return nil }
        let u = num.uint64Value
        return Int64(bitPattern: u)
    }
}
