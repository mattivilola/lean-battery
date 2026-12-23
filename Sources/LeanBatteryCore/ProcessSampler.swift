import Darwin
import Foundation

/// Low-overhead in-process sampler using `libproc` + `sysctl`.
/// Never forks `ps` or `top`, and requires no root privileges.
public final class ProcessSampler: @unchecked Sendable {
    private struct PreviousSample {
        let totalCPUNanos: UInt64
        let wallTime: TimeInterval
    }

    private let lock = NSLock()
    private var previous: [ProcessKey: PreviousSample] = [:]
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64
    private let targetUID: uid_t?
    private let selfPID: pid_t

    public init(currentUserOnly: Bool = true) {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer)
        self.timebaseDenom = UInt64(max(1, info.denom))
        self.targetUID = currentUserOnly ? getuid() : nil
        self.selfPID = getpid()
    }

    public func reset() {
        lock.lock()
        previous.removeAll(keepingCapacity: true)
        lock.unlock()
    }

    public func sample(now: Date = Date()) -> [ProcessSample] {
        let wallNow = ProcessInfo.processInfo.systemUptime
        let pids = listAllPIDs()
        guard !pids.isEmpty else { return [] }

        lock.lock()
        let prevSnapshot = previous
        lock.unlock()

        var nextSnapshot: [ProcessKey: PreviousSample] = [:]
        nextSnapshot.reserveCapacity(pids.count)
        var results: [ProcessSample] = []
        results.reserveCapacity(256)

        for pid in pids where pid > 0 && pid != selfPID {
            var bsd = proc_bsdinfo()
            let bsdSize = MemoryLayout<proc_bsdinfo>.stride
            let gotBSD = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(bsdSize))
            guard gotBSD == Int32(bsdSize) else { continue }
            guard bsd.pbi_status != UInt32(SZOMB) else { continue }

            if let uid = targetUID, bsd.pbi_uid != uid {
                continue
            }

            var task = proc_taskinfo()
            let taskSize = MemoryLayout<proc_taskinfo>.stride
            let gotTask = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, Int32(taskSize))
            guard gotTask == Int32(taskSize) else { continue }

            let startTime = Int64(bsd.pbi_start_tvsec)
            let key = ProcessKey(pid: pid, startTime: startTime)

            let rawTicks = task.pti_total_user &+ task.pti_total_system
            let cpuNanos = (rawTicks / timebaseDenom) &* timebaseNumer

            nextSnapshot[key] = PreviousSample(totalCPUNanos: cpuNanos, wallTime: wallNow)

            let cpuPercent: Double
            if let prev = prevSnapshot[key] {
                let dt = wallNow - prev.wallTime
                if dt > 0.05, cpuNanos >= prev.totalCPUNanos {
                    let dCPU = Double(cpuNanos - prev.totalCPUNanos) / 1_000_000_000.0
                    cpuPercent = (dCPU / dt) * 100.0
                } else {
                    cpuPercent = 0.0
                }
            } else {
                cpuPercent = 0.0
            }

            let path = executablePath(for: pid)
            let comm = withUnsafePointer(to: bsd.pbi_name) { ptr in
                ptr.withMemoryRebound(to: CChar.self, capacity: Int(2 * MAXCOMLEN)) {
                    String(cString: $0)
                }
            }
            let name = !comm.isEmpty ? comm : (path as NSString).lastPathComponent
            // Don't attribute detached bundled CLI helpers (like git fsmonitor--daemon) to a GUI app.
            let isDetachedCLI = name == "git" || path.contains("/git-core/")
            let appName = isDetachedCLI ? nil : extractAppName(from: path)

            // Only query KERN_PROCARGS2 for node/helper/codex processes to keep overhead minimal.
            let needsArgs = Self.shouldReadCommandLine(name: name, path: path)
            let cmdLine = needsArgs ? commandLine(for: pid) : ""

            results.append(ProcessSample(
                pid: pid,
                ppid: pid_t(bsd.pbi_ppid),
                startTime: startTime,
                name: name,
                appName: appName,
                executablePath: path,
                commandLine: cmdLine,
                cpuPercent: cpuPercent,
                residentBytes: task.pti_resident_size
            ))
        }

        lock.lock()
        previous = nextSnapshot
        lock.unlock()

        return results
    }

    /// Reads just the start timestamp for a PID to verify it hasn't been recycled before signaling.
    public static func startTime(for pid: pid_t) -> Int64? {
        var bsd = proc_bsdinfo()
        let bsdSize = MemoryLayout<proc_bsdinfo>.stride
        let got = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(bsdSize))
        guard got == Int32(bsdSize), bsd.pbi_status != UInt32(SZOMB) else { return nil }
        return Int64(bsd.pbi_start_tvsec)
    }

    /// Returns `true` if `pid` is still running (non-zombie) with the exact same start timestamp.
    public static func isAlive(pid: pid_t, startTime: Int64) -> Bool {
        Self.startTime(for: pid) == startTime
    }

    /// Returns the owning UID of `pid`, or `nil` if the process no longer exists.
    public static func processUID(for pid: pid_t) -> uid_t? {
        var bsd = proc_bsdinfo()
        let bsdSize = MemoryLayout<proc_bsdinfo>.stride
        let got = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(bsdSize))
        guard got == Int32(bsdSize) else { return nil }
        return bsd.pbi_uid
    }

    private static let argInspectNames: Set<String> = [
        "node", "bun", "deno", "npm", "pnpm", "yarn", "tsx", "esbuild", "python3", "python",
    ]

    private static func shouldReadCommandLine(name: String, path: String) -> Bool {
        if argInspectNames.contains(name) { return true }
        let lower = path.lowercased()
        return lower.contains("cua_node")
            || lower.contains("codex")
            || lower.contains("claude")
            || lower.contains("cursor")
            || lower.contains("antigravity")
            || lower.contains("mcp")
    }

    private func listAllPIDs() -> [pid_t] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        let capacity = Int(estimated) + 128
        var buffer = [pid_t](repeating: 0, count: capacity)
        let bytes = Int32(capacity * MemoryLayout<pid_t>.stride)
        let count = buffer.withUnsafeMutableBytes { ptr in
            proc_listallpids(ptr.baseAddress, bytes)
        }
        guard count > 0 else { return [] }
        return Array(buffer.prefix(Int(count)))
    }

    private func executablePath(for pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096) // PROC_PIDPATHINFO_MAXSIZE
        let len = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard len > 0 else { return "" }
        return buffer.withUnsafeBufferPointer { ptr in
            String(decoding: ptr.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        }
    }

    private func commandLine(for pid: pid_t) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else {
            return ""
        }
        let capped = min(size, 16_384)
        var data = [UInt8](repeating: 0, count: capped)
        var actualSize = capped
        guard sysctl(&mib, 3, &data, &actualSize, nil, 0) == 0, actualSize > MemoryLayout<Int32>.size else {
            return ""
        }

        let argc = data.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0 else { return "" }

        var idx = MemoryLayout<Int32>.size
        // Skip exec_path and trailing NULs.
        while idx < actualSize && data[idx] != 0 { idx += 1 }
        while idx < actualSize && data[idx] == 0 { idx += 1 }

        var parts: [String] = []
        parts.reserveCapacity(Int(min(argc, 32)))
        var remaining = argc
        while idx < actualSize && remaining > 0 {
            let start = idx
            while idx < actualSize && data[idx] != 0 { idx += 1 }
            if idx > start {
                parts.append(String(decoding: data[start..<idx], as: UTF8.self))
            }
            while idx < actualSize && data[idx] == 0 { idx += 1 }
            remaining -= 1
        }
        return parts.joined(separator: " ")
    }

    private func extractAppName(from path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        let bundlePath = String(path[..<range.upperBound]).dropLast()
        let base = (String(bundlePath) as NSString).lastPathComponent
        if base.hasSuffix(".app") {
            let trimmed = String(base.dropLast(4))
            // Return top-level .app name when inside Contents/Frameworks/.../Helper.app
            if let firstRange = path.range(of: "/Applications/") ?? path.range(of: "/Users/") {
                let sub = path[firstRange.lowerBound...]
                if let appEnd = sub.range(of: ".app/") {
                    let top = (String(sub[..<appEnd.lowerBound]) as NSString).lastPathComponent
                    return normalizeAppName(top)
                }
            }
            return normalizeAppName(trimmed)
        }
        return nil
    }

    private func normalizeAppName(_ raw: String) -> String {
        switch raw {
        case "Docker": return "Docker Desktop"
        case "Visual Studio Code": return "VS Code"
        default: return raw
        }
    }
}
