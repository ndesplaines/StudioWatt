import Foundation
import Darwin
import IOKit
import Combine

struct UtilizationSnapshot: Equatable {
    var cpu: Double = 0                 // 0…1, all cores
    var cores: [Double] = []            // 0…1 per logical core
    var gpu: Double?                    // 0…1 (IOAccelerator "Device Utilization %")
    var memoryUsedBytes: UInt64 = 0     // app + wired + compressed (Activity Monitor "Memory Used")
    var memoryTotalBytes: UInt64 = 0
    var memoryPressure: Double = 0      // 0…1 (100 − kern.memorystatus_level)
    var swapUsedBytes: UInt64 = 0
    var diskReadBps: Double = 0
    var diskWriteBps: Double = 0
    var netInBps: Double = 0
    var netOutBps: Double = 0
    var cpuTempC: Double?
    var gpuTempC: Double?
    var fanRPM: Double?
    var thermalState: ProcessInfo.ThermalState = .nominal
    var load1: Double = 0

    var memoryFraction: Double {
        memoryTotalBytes > 0 ? Double(memoryUsedBytes) / Double(memoryTotalBytes) : 0
    }
}

/// Samples system-wide utilization once per second. Everything here is readable without root.
final class UtilizationMonitor: ObservableObject {
    static let historyLength = 120

    @Published private(set) var snapshot = UtilizationSnapshot()
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var gpuHistory: [Double] = []

    private let host = mach_host_self()
    private let smc = SMC()
    private var timer: Timer?
    private var prevCPU: [[UInt32]] = []
    private var prevDisk: (read: UInt64, write: UInt64, at: Date)?
    private var prevNet: (rx: UInt64, tx: UInt64, at: Date)?
    private(set) var cpuTempKeys: [String] = []
    private(set) var gpuTempKeys: [String] = []
    private(set) var fanCount = 0
    private var sensorsDiscovered = false

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        discoverSensorsIfNeeded()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 0.15
        RunLoop.main.add(t, forMode: .common)
        timer = t
        sample()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        prevDisk = nil
        prevNet = nil
    }

    /// One synchronous sample (used by tests and --diagnose).
    @discardableResult
    func sampleNow() -> UtilizationSnapshot {
        discoverSensorsIfNeeded()
        sample()
        return snapshot
    }

    // MARK: - Sampling

    private func sample() {
        let now = Date()
        var s = UtilizationSnapshot()
        (s.cpu, s.cores) = sampleCPU()
        s.gpu = Self.sampleGPU()
        (s.memoryUsedBytes, s.memoryTotalBytes) = sampleMemory()
        if let level = SystemInfo.sysctlUInt64("kern.memorystatus_level") {
            s.memoryPressure = min(max(1 - Double(level) / 100, 0), 1)
        }
        s.swapUsedBytes = Self.swapUsed()

        let disk = Self.diskBytes()
        if let p = prevDisk {
            let dt = max(now.timeIntervalSince(p.at), 0.001)
            s.diskReadBps = Double(disk.read &- p.read) / dt
            s.diskWriteBps = Double(disk.write &- p.write) / dt
            if disk.read < p.read || disk.write < p.write { s.diskReadBps = 0; s.diskWriteBps = 0 }
        }
        prevDisk = (disk.read, disk.write, now)

        let net = Self.networkBytes()
        if let p = prevNet {
            let dt = max(now.timeIntervalSince(p.at), 0.001)
            s.netInBps = net.rx >= p.rx ? Double(net.rx - p.rx) / dt : 0
            s.netOutBps = net.tx >= p.tx ? Double(net.tx - p.tx) / dt : 0
        }
        prevNet = (net.rx, net.tx, now)

        s.cpuTempC = average(cpuTempKeys)
        s.gpuTempC = average(gpuTempKeys)
        if fanCount > 0 {
            let rpms = (0..<fanCount).compactMap { smc?.readDouble("F\($0)Ac") }.filter { $0 >= 0 && $0 < 20000 }
            s.fanRPM = rpms.isEmpty ? nil : rpms.reduce(0, +) / Double(rpms.count)
        }
        s.thermalState = ProcessInfo.processInfo.thermalState
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { s.load1 = loads[0] }

        snapshot = s
        cpuHistory.append(s.cpu)
        gpuHistory.append(s.gpu ?? 0)
        if cpuHistory.count > Self.historyLength { cpuHistory.removeFirst(cpuHistory.count - Self.historyLength) }
        if gpuHistory.count > Self.historyLength { gpuHistory.removeFirst(gpuHistory.count - Self.historyLength) }
    }

    // MARK: CPU (host_processor_info tick deltas)

    private func sampleCPU() -> (Double, [Double]) {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return (0, []) }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)),
                          vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
        }
        let stride = Int(CPU_STATE_MAX)
        var ticks: [[UInt32]] = []
        for i in 0..<Int(cpuCount) {
            let b = stride * i
            ticks.append([UInt32(bitPattern: info[b + Int(CPU_STATE_USER)]),
                          UInt32(bitPattern: info[b + Int(CPU_STATE_SYSTEM)]),
                          UInt32(bitPattern: info[b + Int(CPU_STATE_IDLE)]),
                          UInt32(bitPattern: info[b + Int(CPU_STATE_NICE)])])
        }
        defer { prevCPU = ticks }
        guard prevCPU.count == ticks.count else { return (0, Array(repeating: 0, count: ticks.count)) }

        var cores: [Double] = []
        var busyAll = 0.0, totalAll = 0.0
        for (cur, prev) in zip(ticks, prevCPU) {
            let user = Double(cur[0] &- prev[0]), sys = Double(cur[1] &- prev[1])
            let idle = Double(cur[2] &- prev[2]), nice = Double(cur[3] &- prev[3])
            let busy = user + sys + nice, total = busy + idle
            cores.append(total > 0 ? busy / total : 0)
            busyAll += busy
            totalAll += total
        }
        return (totalAll > 0 ? busyAll / totalAll : 0, cores)
    }

    // MARK: GPU (IOAccelerator PerformanceStatistics)

    static func sampleGPU() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                let pct = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
                    ?? (stats["GPU Activity(%)"] as? NSNumber)?.doubleValue
                if let pct { best = max(best ?? 0, min(max(pct / 100, 0), 1)) }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return best
    }

    // MARK: Memory

    private func sampleMemory() -> (UInt64, UInt64) {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        let total = SystemInfo.memoryBytes
        guard kr == KERN_SUCCESS else { return (0, total) }
        let page = SystemInfo.sysctlUInt64("hw.pagesize") ?? 16384
        let app = UInt64(stats.internal_page_count) &- UInt64(min(stats.purgeable_count, stats.internal_page_count))
        let used = (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
        return (min(used, total), total)
    }

    static func swapUsed() -> UInt64 {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return 0 }
        return usage.xsu_used
    }

    // MARK: Disk (IOBlockStorageDriver cumulative statistics)

    static func diskBytes() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0, write: UInt64 = 0
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any] {
                read &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                write &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return (read, write)
    }

    // MARK: Network (64-bit interface counters; physical "en*" interfaces only)

    static func networkBytes() -> (rx: UInt64, tx: UInt64) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return (0, 0) }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return (0, 0) }

        var rx: UInt64 = 0, tx: UInt64 = 0
        var offset = 0
        buf.withUnsafeBytes { raw in
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let hdr = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                let msgLen = Int(hdr.ifm_msglen)
                guard msgLen > 0 else { break }
                if Int32(hdr.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(h2.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        rx &+= h2.ifm_data.ifi_ibytes
                        tx &+= h2.ifm_data.ifi_obytes
                    }
                }
                offset += msgLen
            }
        }
        return (rx, tx)
    }

    // MARK: Temperatures & fans (SMC)

    private func discoverSensorsIfNeeded() {
        guard !sensorsDiscovered, let smc else { return }
        sensorsDiscovered = true
        // Apple silicon: Tp* = performance-core die, Te* = efficiency-core die, Tg* = GPU die.
        cpuTempKeys = smc.discoverKeys(prefixes: ["Tp", "Te"], range: 5...130)
        gpuTempKeys = smc.discoverKeys(prefixes: ["Tg"], range: 5...130)
        if cpuTempKeys.isEmpty { cpuTempKeys = smc.discoverKeys(prefixes: ["TC"], range: 5...130) } // Intel
        fanCount = Int(smc.readDouble("FNum") ?? 0)
    }

    private func average(_ keys: [String]) -> Double? {
        guard let smc, !keys.isEmpty else { return nil }
        let values = keys.compactMap { smc.readDouble($0) }.filter { (5...130).contains($0) }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
