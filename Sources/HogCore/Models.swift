import Foundation

/// One running process with its rates over the last interval.
public struct ProcInfo: Identifiable, Sendable {
    public var pid: Int32
    public var ppid: Int32
    public var uid: UInt32
    public var startUs: UInt64
    public var user = ""
    public var name = ""
    public var path = ""
    /// Bundle that owns the process, if any.
    public var appPath: String?
    public var stopped = false
    /// Sent to the economical cores by us or by the system.
    public var tamed = false
    /// Counters came from `ps`: the process belongs to someone else, memory is RSS, disk and energy are unknown.
    public var limited = false
    public var cpu = 0.0  // percent of one core
    public var memory: UInt64 = 0
    public var gpu = 0.0  // percent
    public var diskRead = 0.0  // bytes per second
    public var diskWrite = 0.0
    public var netIn = 0.0
    public var netOut = 0.0
    public var watts = 0.0
    public var threads = 0

    public init(pid: Int32, ppid: Int32 = 1, uid: UInt32 = 501, startUs: UInt64 = 0) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.startUs = startUs
    }

    public var id: String { "\(pid)-\(startUs)" }
}

public enum Metric: String, CaseIterable, Sendable {
    case name, cpu, memory, gpu, disk, network, watts, threads, pid, user
}

/// A line of the table: a process, or an app with all its helpers.
public struct Row: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let main: ProcInfo
    public let procs: [ProcInfo]
    public let isGroup: Bool
    public let cpu, gpu, disk, network, watts: Double
    public let memory: UInt64
    public let threads: Int

    public init(id: String, name: String, main: ProcInfo, procs: [ProcInfo], isGroup: Bool) {
        self.id = id
        self.name = name
        self.main = main
        self.procs = procs
        self.isGroup = isGroup
        cpu = procs.reduce(0) { $0 + $1.cpu }
        gpu = procs.reduce(0) { $0 + $1.gpu }
        disk = procs.reduce(0) { $0 + $1.diskRead + $1.diskWrite }
        network = procs.reduce(0) { $0 + $1.netIn + $1.netOut }
        watts = procs.reduce(0) { $0 + $1.watts }
        memory = procs.reduce(0) { $0 + $1.memory }
        threads = procs.reduce(0) { $0 + $1.threads }
    }

    public func value(_ metric: Metric) -> Double {
        switch metric {
        case .cpu: cpu
        case .memory: Double(memory)
        case .gpu: gpu
        case .disk: disk
        case .network: network
        case .watts: watts
        case .threads: Double(threads)
        case .pid: Double(main.pid)
        case .name, .user: 0
        }
    }
}

public struct MemoryInfo: Sendable {
    public var total: UInt64 = 0
    public var app: UInt64 = 0
    public var wired: UInt64 = 0
    public var compressed: UInt64 = 0
    public var cached: UInt64 = 0
    public var swapUsed: UInt64 = 0
    /// 1 normal, 2 warning, 4 critical.
    public var pressure = 1
    public var used: UInt64 { app + wired + compressed }
    public var free: UInt64 { total > used + cached ? total - used - cached : 0 }
    public var usedShare: Double { total == 0 ? 0 : Double(used) / Double(total) }
}

public struct BatteryInfo: Sendable {
    public var percent = 0
    public var charging = false
    public var plugged = false
    public var cycles = 0
    public var health: Double?
    public var celsius: Double?
    /// Positive while charging.
    public var watts = 0.0
    public var minutesLeft: Int?
}

public struct VolumeInfo: Identifiable, Sendable {
    public var id: String { path }
    public var name: String
    public var path: String
    public var total: Int64
    public var available: Int64
}

public struct SystemInfo: Sendable {
    public var cores: [Double] = []  // 0...100 each
    public var cpu = 0.0  // 0...100 over all cores
    public var load: [Double] = []
    public var memory = MemoryInfo()
    public var gpu: Double?
    public var gpuMemory: UInt64?
    public var diskRead = 0.0
    public var diskWrite = 0.0
    public var netIn = 0.0
    public var netOut = 0.0
    public var battery: BatteryInfo?
    public var volumes: [VolumeInfo] = []
    public var cpuTemp: Double?
    public var gpuTemp: Double?
    public var ssdTemp: Double?
    public var fans: [Double] = []
    public var thermal = ProcessInfo.ThermalState.nominal
    public init() {}
}

public struct Snapshot: Sendable {
    public var time = Date()
    public var procs: [ProcInfo] = []
    /// What the monitor itself takes, with the system tools it starts.
    public var ownCpu = 0.0
    public var ownMemory: UInt64 = 0
    public var system = SystemInfo()
    public init() {}
}

public struct PortInfo: Identifiable, Hashable, Sendable {
    public var id: String { "\(pid)-\(address)-\(port)" }
    public var pid: Int32
    public var command: String
    public var user: String
    public var address: String
    public var port: Int
}
