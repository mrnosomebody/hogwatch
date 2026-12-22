import CSys
import Darwin
import Foundation
import IOKit

/// Load of the processor since the previous call. Costs microseconds, so the menu bar has its own.
public final class CpuMeter {
    private var last: [(busy: UInt64, total: UInt64)] = []
    private let host = mach_host_self()

    public init() {}

    public func read() -> (total: Double, cores: [Double]) {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return (0, []) }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(size) * MemoryLayout<integer_t>.stride)) }
        var ticks: [(busy: UInt64, total: UInt64)] = []
        for c in 0..<Int(count) {
            func t(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[c * Int(CPU_STATE_MAX) + Int(state)])) }
            let busy = t(CPU_STATE_USER) + t(CPU_STATE_SYSTEM) + t(CPU_STATE_NICE)
            ticks.append((busy, busy + t(CPU_STATE_IDLE)))
        }
        defer { last = ticks }
        guard last.count == ticks.count else { return (0, ticks.map { _ in 0 }) }
        var cores: [Double] = [], busy = 0.0, total = 0.0
        for (n, o) in zip(ticks, last) {
            let b = delta(n.busy, o.busy), t = delta(n.total, o.total)
            cores.append(t > 0 ? min(100, b / t * 100) : 0)
            busy += b
            total += t
        }
        return (total > 0 ? min(100, busy / total * 100) : 0, cores)
    }
}

/// Memory and traffic for the menu bar: two cheap questions to the kernel, no tools are started.
public final class LightMeter {
    private let system = SystemSampler()
    private var last: (i: UInt64, o: UInt64, at: UInt64)?

    public init() {}

    public func memory() -> Double { system.memory().usedShare * 100 }

    /// Bytes per second since the previous call.
    public func network() -> (down: Double, up: Double, seconds: Double) {
        var i: UInt64 = 0, o: UInt64 = 0
        guard cs_net_total(&i, &o) else { return (0, 0, 0) }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        defer { last = (i, o, now) }
        guard let last, now > last.at else { return (0, 0, 0) }
        let dt = Double(now - last.at) / 1e9
        return (delta(i, last.i) / dt, delta(o, last.o) / dt, dt)
    }
}

/// Counters of the whole machine. Not thread safe: used from one queue.
final class SystemSampler {
    private let meter = CpuMeter()
    private var lastDisk: (r: UInt64, w: UInt64)?
    private var lastNet: (i: UInt64, o: UInt64)?
    private var lastTime: UInt64 = 0
    private var volumes: [VolumeInfo] = []
    private var volumesAt = Date.distantPast
    private var sensors = SystemInfo()
    private var sensorsAt: UInt64 = 0
    private let host = mach_host_self()

    /// `full` is for the screen; the background needs only load, memory and heat.
    func sample(full: Bool) -> SystemInfo {
        var s = SystemInfo()
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let dt = lastTime == 0 ? 0 : Double(now - lastTime) / 1e9
        lastTime = now

        (s.cpu, s.cores) = meter.read()
        s.memory = memory()
        if now - sensorsAt > 9_500_000_000 || sensorsAt == 0 {
            // Asking the sensors is slow and heat changes slowly.
            sensorsAt = now
            sensors = SystemInfo()
            temperatures(&sensors)
            var fans = [Double](repeating: 0, count: 8)
            sensors.fans = Array(fans.prefix(Int(cs_fans(&fans, 8))))
        }
        s.cpuTemp = sensors.cpuTemp
        s.gpuTemp = sensors.gpuTemp
        s.ssdTemp = sensors.ssdTemp
        s.fans = sensors.fans
        s.thermal = ProcessInfo.processInfo.thermalState
        guard full else {
            lastDisk = nil
            lastNet = nil
            return s
        }
        gpu(&s)
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) == 3 { s.load = load }

        let disk = Self.diskBytes()
        if let old = lastDisk, dt > 0 {
            s.diskRead = delta(disk.r, old.r) / dt
            s.diskWrite = delta(disk.w, old.w) / dt
        }
        lastDisk = disk

        var i: UInt64 = 0, o: UInt64 = 0
        if cs_net_total(&i, &o) {
            if let old = lastNet, dt > 0 {
                s.netIn = delta(i, old.i) / dt
                s.netOut = delta(o, old.o) / dt
            }
            lastNet = (i, o)
        }

        s.battery = Self.battery()
        if Date().timeIntervalSince(volumesAt) > 30 {
            volumes = Self.readVolumes()
            volumesAt = Date()
        }
        s.volumes = volumes
        return s
    }

    func memory() -> MemoryInfo {
        var m = MemoryInfo()
        m.total = ProcessInfo.processInfo.physicalMemory
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let ok = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return m }
        let page = UInt64(getpagesize())
        let purgeable = UInt64(vm.purgeable_count), internalPages = UInt64(vm.internal_page_count)
        m.app = (internalPages > purgeable ? internalPages - purgeable : 0) * page
        m.wired = UInt64(vm.wire_count) * page
        m.compressed = UInt64(vm.compressor_page_count) * page
        m.cached = (UInt64(vm.external_page_count) + purgeable) * page
        var swap = xsw_usage()
        var len = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &len, nil, 0) == 0 { m.swapUsed = swap.xsu_used }
        var level: Int32 = 1
        len = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &len, nil, 0) == 0 { m.pressure = Int(level) }
        return m
    }

    private func gpu(_ s: inout SystemInfo) {
        Registry.each("IOAccelerator") { entry in
            guard let stats = Registry.property(entry, "PerformanceStatistics") as? [String: Any] else { return }
            if let v = (stats["Device Utilization %"] as? NSNumber)?.doubleValue { s.gpu = max(s.gpu ?? 0, v) }
            if let v = (stats["In use system memory"] as? NSNumber)?.uint64Value { s.gpuMemory = max(s.gpuMemory ?? 0, v) }
        }
    }

    private static func diskBytes() -> (r: UInt64, w: UInt64) {
        var r: UInt64 = 0, w: UInt64 = 0
        Registry.each("IOBlockStorageDriver") { entry in
            guard let stats = Registry.property(entry, "Statistics") as? [String: Any] else { return }
            r += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            w += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return (r, w)
    }

    private static func battery() -> BatteryInfo? {
        var result: BatteryInfo?
        Registry.each("AppleSmartBattery") { entry in
            func int(_ key: String) -> Int? { (Registry.property(entry, key) as? NSNumber).map { Int(truncatingIfNeeded: $0.int64Value) } }
            guard (Registry.property(entry, "BatteryInstalled") as? Bool) != false, let now = int("CurrentCapacity"), let max = int("MaxCapacity"), max > 0 else { return }
            var b = BatteryInfo()
            b.percent = now * 100 / max
            b.charging = (Registry.property(entry, "IsCharging") as? Bool) ?? false
            b.plugged = (Registry.property(entry, "ExternalConnected") as? Bool) ?? false
            b.cycles = int("CycleCount") ?? 0
            if let design = int("DesignCapacity"), design > 0, let full = int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity") {
                b.health = min(100, Double(full) / Double(design) * 100)
            }
            if let t = int("Temperature") { b.celsius = Double(t) / 100 }
            if let a = int("Amperage"), let v = int("Voltage") { b.watts = Double(a) * Double(v) / 1e6 }
            if let t = int("TimeRemaining"), t > 0, t < 6000 { b.minutesLeft = t }
            result = b
        }
        return result
    }

    private static func readVolumes() -> [VolumeInfo] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeIsBrowsableKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? []).compactMap { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)), let total = v.volumeTotalCapacity, total > 0 else { return nil }
            // "Important usage" counts space macOS frees by itself; some volumes report 0 for it.
            let important = v.volumeAvailableCapacityForImportantUsage ?? 0
            return VolumeInfo(name: v.volumeName ?? url.lastPathComponent, path: url.path, total: Int64(total),
                              available: important > 0 ? important : Int64(v.volumeAvailableCapacity ?? 0))
        }
    }

    private func temperatures(_ s: inout SystemInfo) {
        var raw = [cs_temp](repeating: cs_temp(), count: 128)
        let n = Int(cs_temps(&raw, 128))
        for t in raw.prefix(n) {
            var copy = t.name
            let name = withUnsafePointer(to: &copy) { $0.withMemoryRebound(to: CChar.self, capacity: 64) { String(cString: $0) } }
            if name.contains("tdie") || name.contains("ACC MTR") { s.cpuTemp = max(s.cpuTemp ?? 0, t.celsius) }
            if name.contains("GPU MTR") { s.gpuTemp = max(s.gpuTemp ?? 0, t.celsius) }
            if name.contains("NAND") { s.ssdTemp = max(s.ssdTemp ?? 0, t.celsius) }
        }
    }
}

/// Growth of a counter; 0 when it was reset.
func delta(_ new: UInt64, _ old: UInt64) -> Double { new >= old ? Double(new - old) : 0 }

enum Registry {
    static func each(_ className: String, _ body: (io_registry_entry_t) -> Void) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let entry = IOIteratorNext(it), entry != 0 {
            body(entry)
            IOObjectRelease(entry)
        }
    }

    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// GPU nanoseconds used by each process since its queues were opened.
    /// The driver's clients are not registered services, so they are found as children of the accelerator.
    static func gpuTimes() -> [Int32: UInt64] {
        var result: [Int32: UInt64] = [:]
        each("IOAccelerator") { accelerator in
            var it: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(accelerator, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &it) == KERN_SUCCESS else { return }
            defer { IOObjectRelease(it) }
            while case let child = IOIteratorNext(it), child != 0 {
                defer { IOObjectRelease(child) }
                guard let creator = property(child, "IOUserClientCreator") as? String, let pid = creatorPid(creator) else { continue }
                var ns = (property(child, "accumulatedGPUTime") as? NSNumber)?.uint64Value ?? 0
                for use in property(child, "AppUsage") as? [[String: Any]] ?? [] {
                    ns += (use["accumulatedGPUTime"] as? NSNumber)?.uint64Value ?? 0
                }
                result[pid, default: 0] += ns
            }
        }
        return result
    }

    /// "pid 123, WindowServer"
    static func creatorPid(_ text: String) -> Int32? {
        guard text.hasPrefix("pid ") else { return nil }
        return Int32(text.dropFirst(4).prefix { $0.isNumber })
    }
}
