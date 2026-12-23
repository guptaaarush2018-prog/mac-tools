import Foundation
import Darwin

struct ProcSample {
    let pid: pid_t
    let name: String       // executable name
    let app: String        // outermost .app bundle name, or the executable name
    let appPath: String?   // path to that .app bundle, for its icon
    let path: String
    var cpu: Double        // percent of one core
    var mem: UInt64        // bytes (footprint when available, else RSS)
}

struct SystemSample {
    var cpuUser = 0.0, cpuSys = 0.0          // percent of all cores
    var memUsed: UInt64 = 0, memTotal: UInt64 = 0
    var memCompressed: UInt64 = 0, memWired: UInt64 = 0
    var swapUsed: UInt64 = 0
    var pressure = 1                          // 1 normal, 2 warning, 4 critical
    var cpuTotal: Double { cpuUser + cpuSys }

    enum MemState: String { case healthy, strained, critical = "out of memory" }

    /// The kernel's pressure level lags: it can sit at "warning" while swap is exhausted and
    /// macOS is pausing apps. Swap in use, relative to RAM, is the better early signal.
    var memState: MemState {
        let swapGB = Double(swapUsed) / 1_073_741_824, ramGB = Double(memTotal) / 1_073_741_824
        if pressure >= 4 || (ramGB > 0 && swapGB >= ramGB * 0.3) { return .critical }   // 16 GB Mac: 4.8 GB swap
        if pressure >= 2 || (ramGB > 0 && swapGB >= ramGB * 0.15) { return .strained }  // 2.4 GB
        return .healthy
    }

    /// One plain-language line saying what the numbers mean, or nil when all is well.
    var explanation: String? {
        var parts: [String] = []
        if memState == .critical { parts.append("Swap is nearly exhausted: macOS will start pausing apps. Quit the biggest app below.") }
        else if memState == .strained { parts.append("Memory is tight: apps are being compressed and swapped.") }
        if cpuTotal >= 60 && cpuSys > cpuUser {
            parts.append(String(format: "%.0f%% of CPU is the kernel itself, usually compressing/swapping memory, not an app.", cpuSys))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}

/// Collects system and per-process CPU/memory. Processes we own are read with
/// proc_pid_rusage (exact CPU-time deltas and the same "Memory" footprint Activity
/// Monitor shows); everything else (root/system daemons) falls back to ps.
final class Sampler {
    private(set) var system = SystemSample()
    private(set) var procs: [ProcSample] = []

    private var lastCPUTicks: [UInt32]?
    private var lastProcTime: [pid_t: UInt64] = [:]   // nanoseconds of CPU time
    private var lastSampleAt: UInt64 = 0
    private let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()

    func sample() {
        sampleSystem()
        sampleProcs()
    }

    // MARK: System

    private func sampleSystem() {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let t = [load.cpu_ticks.0, load.cpu_ticks.1, load.cpu_ticks.2, load.cpu_ticks.3] // user, sys, idle, nice
            if let l = lastCPUTicks {
                let d = zip(t, l).map { Double($0 &- $1) }
                let total = d.reduce(0, +)
                if total > 0 {
                    system.cpuUser = (d[0] + d[3]) / total * 100
                    system.cpuSys = d[1] / total * 100
                }
            }
            lastCPUTicks = t
        }

        var vm = vm_statistics64()
        var vmCount = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let vkr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &vmCount)
            }
        }
        let page = UInt64(vm_kernel_page_size)
        if vkr == KERN_SUCCESS {
            // Activity Monitor's "Memory Used" = App Memory + Wired + Compressed.
            let app = UInt64(vm.internal_page_count) &- UInt64(vm.purgeable_count)
            system.memWired = UInt64(vm.wire_count) * page
            system.memCompressed = UInt64(vm.compressor_page_count) * page
            system.memUsed = app * page + system.memWired + system.memCompressed
        }
        system.memTotal = sysctlU64("hw.memsize")

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { system.swapUsed = swap.xsu_used }

        var level: Int32 = 1
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 {
            system.pressure = Int(level)
        }
    }

    private func sysctlU64(_ name: String) -> UInt64 {
        var v: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname(name, &v, &size, nil, 0)
        return v
    }

    // MARK: Processes

    private func sampleProcs() {
        let now = mach_absolute_time()
        let elapsedNs = lastSampleAt == 0 ? 0 : Double(now - lastSampleAt) * timebase
        lastSampleAt = now

        var result: [ProcSample] = []
        var times: [pid_t: UInt64] = [:]

        for row in psRows() {
            var cpu = row.pcpu
            var mem = row.rss
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(row.pid, RUSAGE_INFO_V4, $0)
                }
            } == 0
            if ok {
                let t = UInt64(Double(info.ri_user_time + info.ri_system_time) * timebase)
                times[row.pid] = t
                mem = info.ri_phys_footprint
                if elapsedNs > 0, let prev = lastProcTime[row.pid], t >= prev {
                    cpu = Double(t - prev) / elapsedNs * 100
                }
            }
            let (app, appPath) = Sampler.owningApp(row.path)
            result.append(ProcSample(pid: row.pid,
                                     name: (row.path as NSString).lastPathComponent,
                                     app: app, appPath: appPath, path: row.path,
                                     cpu: cpu, mem: mem))
        }
        lastProcTime = times
        procs = result
    }

    private struct PSRow { let pid: pid_t; let rss: UInt64; let pcpu: Double; let path: String }

    private func psRows() -> [PSRow] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-axww", "-o", "pid=,rss=,pcpu=,comm="]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        let me = getpid()
        var rows: [PSRow] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = pid_t(parts[0]), pid != me, pid > 0,
                  let rss = UInt64(parts[1]), let pcpu = Double(parts[2]) else { continue }
            rows.append(PSRow(pid: pid, rss: rss * 1024, pcpu: pcpu, path: String(parts[3])))
        }
        return rows
    }

    /// "/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper.app/…"
    /// belongs to "Google Chrome" — the outermost bundle, so helpers group with their app.
    static func owningApp(_ path: String) -> (String, String?) {
        if let r = path.range(of: ".app/") ?? (path.hasSuffix(".app") ? path.range(of: ".app", options: .backwards) : nil) {
            let bundle = String(path[..<r.upperBound]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let full = path.hasPrefix("/") ? "/" + bundle : bundle
            let name = ((full as NSString).lastPathComponent as NSString).deletingPathExtension
            return (name, full)
        }
        return ((path as NSString).lastPathComponent, nil)
    }
}
