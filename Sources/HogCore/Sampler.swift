import CSys
import CoreServices
import Darwin
import Foundation

/// Takes a picture of the machine; rates are measured between two calls.
/// Not locked: the owner calls it from one queue only.
public final class Sampler: @unchecked Sendable {
    private struct Key: Hashable { let pid: Int32, start: UInt64 }
    /// What doesn't change while a process lives.
    private struct Identity { let name, path: String, appPath: String? }
    private struct Counters { var cpu: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0, energy: UInt64 = 0, gpu: UInt64?, limited = false }

    private let system = SystemSampler()
    private let net = NetSampler()
    private var identities: [Key: Identity] = [:]
    private var last: [Key: Counters] = [:]
    private var lastTime: UInt64 = 0
    private var users: [UInt32: String] = [:]
    /// Processes of others come from `ps`, which is asked less often than the rest.
    private var ps: [Int32: (rss: UInt64, cpuNs: UInt64)] = [:]
    private var psTime: UInt64 = 0
    private var psRates: [Key: Double] = [:]
    private var ownCpu: UInt64 = 0
    private var netTurn = 0

    public init() {}

    /// `full` is for the screen. Without it traffic, GPU, disks and battery are not asked,
    /// and `ps` runs twice a minute: that is what keeps the monitor light while it only watches.
    public func sample(full: Bool = true) -> Snapshot {
        var snap = Snapshot()
        snap.system = system.sample(full: full)
        if full {
            if netTurn % 2 == 0 { net.refresh() }
            netTurn += 1
        }

        var list: UnsafeMutablePointer<cs_proc>?
        let count = Int(cs_list(&list))
        guard count > 0, let list else { return snap }
        defer { free(list) }

        let before = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let askPs = psTime == 0 || before - psTime > (full ? 3_500_000_000 : 29_000_000_000)
        var psDt = 0.0
        if askPs {
            ps = Parsing.ps(Shell.run("/bin/ps", ["-axo", "pid=,rss=,time="]).out)
            let t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            psDt = psTime == 0 ? 0 : Double(t - psTime)
            psTime = t
        }
        let gpu = full ? Registry.gpuTimes() : [:]
        let traffic = full ? net.rates : [:]
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let dt = lastTime == 0 ? 0 : Double(now - lastTime)
        lastTime = now

        var counters: [Key: Counters] = [:]
        var alive: [Key: Identity] = [:]
        var rates: [Key: Double] = [:]
        snap.procs.reserveCapacity(count)
        for i in 0..<count {
            let raw = list[i]
            if raw.status == 5 { continue }  // already dead, waits for its parent
            let key = Key(pid: raw.pid, start: raw.start_us)
            var p = ProcInfo(pid: raw.pid, ppid: raw.ppid, uid: raw.uid, startUs: raw.start_us)
            let who = identities[key] ?? identify(raw)
            alive[key] = who
            p.name = who.name
            p.path = who.path
            p.appPath = who.appPath
            p.user = user(raw.uid)
            p.stopped = raw.status == 4

            var c = Counters()
            c.gpu = full ? gpu[raw.pid] ?? 0 : nil
            var u = cs_usage()
            if cs_usage_get(raw.pid, &u) {
                c.cpu = u.cpu_ns
                c.read = u.disk_read
                c.written = u.disk_written
                c.energy = u.energy_nj
                p.memory = u.footprint
                if full {
                    p.threads = Int(cs_threads(raw.pid))
                    p.tamed = Killer.isTamed(raw.pid)
                }
            } else {
                p.limited = true
                c.limited = true
                c.cpu = ps[raw.pid]?.cpuNs ?? 0
                p.memory = ps[raw.pid]?.rss ?? 0
            }
            // A process born since the last picture has no earlier counters; it gets its rate next time.
            if dt > 0, let old = last[key], old.limited == c.limited {
                if !c.limited { p.cpu = delta(c.cpu, old.cpu) / dt * 100 }
                else if askPs, psDt > 0 { p.cpu = delta(c.cpu, old.cpu) / psDt * 100 }
                else { p.cpu = psRates[key] ?? 0 }
                if let new = c.gpu, let was = old.gpu { p.gpu = min(100, delta(new, was) / dt * 100) }
                p.diskRead = delta(c.read, old.read) / dt * 1e9
                p.diskWrite = delta(c.written, old.written) / dt * 1e9
                p.watts = delta(c.energy, old.energy) / dt
            }
            if let t = traffic[raw.pid] {
                p.netIn = t.rx
                p.netOut = t.tx
            }
            if c.limited { rates[key] = p.cpu }
            counters[key] = c
            snap.procs.append(p)
        }
        last = counters
        identities = alive
        psRates = rates
        own(&snap, dt)
        return snap
    }

    private func own(_ snap: inout Snapshot, _ dt: Double) {
        var u = cs_usage()
        guard cs_usage_get(getpid(), &u) else { return }
        var children = rusage()
        getrusage(RUSAGE_CHILDREN, &children)
        func ns(_ t: timeval) -> UInt64 { UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_usec) * 1000 }
        let cpu = u.cpu_ns + ns(children.ru_utime) + ns(children.ru_stime)
        snap.ownMemory = u.footprint
        if ownCpu > 0, dt > 0 { snap.ownCpu = delta(cpu, ownCpu) / dt * 100 }
        ownCpu = cpu
    }

    /// Arguments of a process, empty when it belongs to another user.
    public static func arguments(_ pid: Int32) -> [String] {
        var buf = [CChar](repeating: 0, count: 16384)
        guard cs_args(pid, &buf, Int32(buf.count)) > 0 else { return [] }
        return String(cString: buf).components(separatedBy: "\n")
    }

    /// Folder a process works in, empty when it belongs to another user.
    public static func folder(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return cs_cwd(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    private static func path(_ pid: Int32) -> String {
        var buf = [CChar](repeating: 0, count: 4096)
        return cs_path(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
    }

    /// Everything inside a simulated phone is shown as this program, open or not.
    private static let simulatorApp: String = {
        let found = LSCopyApplicationURLsForBundleIdentifier("com.apple.iphonesimulator" as CFString, nil)?.takeRetainedValue() as? [URL]
        return found?.first?.path ?? "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"
    }()

    private func identify(_ raw: cs_proc) -> Identity {
        var copy = raw.comm
        let comm = withUnsafePointer(to: &copy) { $0.withMemoryRebound(to: CChar.self, capacity: 17) { String(cString: $0) } }
        let path = Self.path(raw.pid)
        var app = Grouping.isSimulated(path) ? Self.simulatorApp : Grouping.appPath(of: path)
        if app == nil, path.contains(".xpc/") {
            // Web pages of Safari and the like run as system services on behalf of an app.
            let owner = cs_responsible(raw.pid)
            if owner != raw.pid { app = Grouping.appPath(of: Self.path(owner)) }
        }
        let program = path.isEmpty ? comm : (path as NSString).lastPathComponent
        let name = raw.pid == 0 ? "kernel_task" : Grouping.displayName(program: program, args: Self.arguments(raw.pid))
        return Identity(name: name, path: path, appPath: app)
    }

    private func user(_ uid: UInt32) -> String {
        if let u = users[uid] { return u }
        let name = getpwuid(uid).map { String(cString: $0.pointee.pw_name) } ?? "\(uid)"
        users[uid] = name
        return name
    }
}

/// Traffic per process. `nettop` takes a moment, so it runs aside and the table shows its latest answer.
final class NetSampler: @unchecked Sendable {
    private let queue = DispatchQueue(label: "hogwatch.net", qos: .utility)
    private let lock = NSLock()
    private var busy = false
    private var last: [Int32: (rx: UInt64, tx: UInt64)] = [:]
    private var lastTime: UInt64 = 0
    private var current: [Int32: (rx: Double, tx: Double)] = [:]

    var rates: [Int32: (rx: Double, tx: Double)] { lock.withLock { current } }

    func refresh() {
        let start = lock.withLock { () -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard start else { return }
        queue.async { [self] in
            let new = Parsing.nettop(Shell.run("/usr/bin/nettop", ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]).out)
            let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            let dt = Double(now - lastTime) / 1e9
            var result: [Int32: (rx: Double, tx: Double)] = [:]
            if lastTime != 0 {
                for (pid, n) in new {
                    guard let o = last[pid] else { continue }
                    result[pid] = (delta(n.rx, o.rx) / dt, delta(n.tx, o.tx) / dt)
                }
            }
            last = new
            lastTime = now
            lock.withLock {
                current = result
                busy = false
            }
        }
    }
}

public enum Ports {
    public static func listening() -> [PortInfo] {
        Parsing.lsof(Shell.run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-FpcLn"]).out)
    }
}
