import Foundation
import IOKit.pwr_mgt

/// Something started for work and probably forgotten: a server of yesterday, a process without its terminal, a simulator.
public struct Leftover: Identifiable, Sendable {
    public enum Kind: Sendable, Equatable {
        /// Started by hand, listens on a port.
        case server
        /// The terminal or program that started it is gone.
        case orphan
        case simulator(udid: String)
        case emulator
    }

    public let kind: Kind
    public let name: String
    public let folder: String
    public let ports: [Int]
    /// The one to stop comes first, then everything it has started.
    public let procs: [ProcInfo]

    public var id: String { procs[0].id }
    public var memory: UInt64 { procs.reduce(0) { $0 + $1.memory } }
    public var cpu: Double { procs.reduce(0) { $0 + $1.cpu } }
    /// The same thing after a restart, to remember "don't remind".
    public var key: String { "left:\(name)|\(folder)" }
    public func age(_ now: Date) -> TimeInterval { max(0, now.timeIntervalSince1970 - Double(procs[0].startUs) / 1e6) }
}

public enum Leftovers {
    /// How old it must be, in seconds.
    public struct Ages: Sendable {
        var orphan = 2 * 3600.0, server = 12 * 3600.0, device = 6 * 3600.0
        public static let normal = Ages()
        /// For pictures of the screens and tests.
        public static let none = Ages(orphan: 0, server: 0, device: 0)
    }

    private static let tools: Set<String> = ["node", "bun", "deno", "ruby", "java", "php", "go", "cargo", "esbuild"]
    private static let shells: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "login"]
    /// Assistants wait for their human for days, and pm2 is a keeper of servers: neither is forgotten.
    private static let notForgotten = ["claude", "codex", "gemini", "pm2", "God Daemon"]

    static func isTool(_ p: ProcInfo) -> Bool {
        let program = (p.path as NSString).lastPathComponent.lowercased()
        // Programs carry their own node or java inside; only the Python of python.org and Homebrew is itself an app.
        if p.path.contains(".app/") { return program == "python" && p.path.contains("/Python.app/") }
        if p.path.contains("/Application Support/"), !p.path.contains("/fnm/") { return false }
        return tools.contains(program) || program.hasPrefix("python")
            || ["/go-build", "/target/debug/", "/target/release/"].contains { p.path.contains($0) }
    }

    private static func isShell(_ p: ProcInfo) -> Bool { shells.contains(p.path.isEmpty ? p.name : (p.path as NSString).lastPathComponent) }

    /// The topmost tool above a process ("npm" above "vite") and whether nobody is left who started it.
    /// Nil when it belongs to a living program or macOS looks after it.
    static func root(of p: ProcInfo, _ byPid: [Int32: ProcInfo], managed: Set<Int32>) -> (top: ProcInfo, orphan: Bool)? {
        var top = p, current = p, byHand = false
        for _ in 0..<40 {
            if managed.contains(current.pid) { return nil }
            if current.ppid <= 1 { return (top, true) }
            // A parent younger than its child is another process with a reused number.
            guard let parent = byPid[current.ppid], parent.startUs <= current.startUs else { return nil }
            if isTool(parent) {
                top = parent
                byHand = false
            } else if isShell(parent) {
                byHand = true
            } else {
                return byHand ? (top, false) : nil
            }
            current = parent
        }
        return nil
    }

    public static func find(_ procs: [ProcInfo], ports: [PortInfo], managed: Set<Int32>, now: Date = Date(), ages: Ages = .normal, me: UInt32 = getuid(),
                            arguments: (Int32) -> [String] = Sampler.arguments, folder: (Int32) -> String = Sampler.folder) -> [Leftover] {
        let byPid = Dictionary(procs.map { ($0.pid, $0) }) { a, _ in a }
        let children = Dictionary(grouping: procs, by: \.ppid)
        let portsOf = Dictionary(grouping: ports, by: \.pid)
        func age(_ p: ProcInfo) -> Double { now.timeIntervalSince1970 - Double(p.startUs) / 1e6 }
        func tree(_ top: ProcInfo) -> [ProcInfo] {
            var result = [top], i = 0, seen: Set<Int32> = [top.pid]
            while i < result.count {
                for c in children[result[i].pid] ?? [] where c.startUs >= result[i].startUs && seen.insert(c.pid).inserted { result.append(c) }
                i += 1
            }
            return result
        }
        var found: [Leftover] = []
        var seen = Set<Int32>()
        for p in procs where p.uid == me && !p.stopped && p.pid > 1 {
            let program = (p.path as NSString).lastPathComponent
            if program == "launchd_sim" {
                guard age(p) >= ages.device, let udid = arguments(p.pid).lazy.compactMap(deviceID).first else { continue }
                let all = tree(p)
                guard all.reduce(0, { $0 + $1.cpu }) < 15 else { continue }
                found.append(Leftover(kind: .simulator(udid: udid), name: "Симулятор iOS", folder: "", ports: [], procs: all))
            } else if program.hasPrefix("qemu-system-") {
                guard age(p) >= ages.device, p.cpu < 30 else { continue }
                let args = arguments(p.pid)
                let device = args.firstIndex(of: "-avd").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? args.first { $0.hasPrefix("@") }.map { String($0.dropFirst()) }
                found.append(Leftover(kind: .emulator, name: "Эмулятор Android" + (device.map { " \($0)" } ?? ""), folder: "", ports: [], procs: tree(p)))
            } else if isTool(p), let (top, orphan) = root(of: p, byPid, managed: managed), seen.insert(top.pid).inserted {
                let all = tree(top)
                let open = Array(Set(all.flatMap { portsOf[$0.pid] ?? [] }.map(\.port))).sorted()
                guard orphan || !open.isEmpty, age(top) >= (orphan ? ages.orphan : ages.server),
                      all.reduce(0, { $0 + $1.cpu }) < 3,
                      // A program under development or a browser under test hangs below: not ours to judge.
                      all.allSatisfy({ $0.uid == me && ($0.appPath == nil || isTool($0)) }),
                      !all.contains(where: { q in notForgotten.contains { q.name.contains($0) } }) else { continue }
                // The one that holds the port says more than "npm".
                let face = all.first { portsOf[$0.pid] != nil } ?? top
                let place = folder(face.pid)
                found.append(Leftover(kind: orphan ? .orphan : .server, name: face.name.lowercased().contains("gradle") ? "Gradle, служба сборки" : face.name,
                                      folder: place == "/" ? "" : place, ports: open, procs: all))
            }
        }
        return found.sorted { ($0.memory, $0.id) > ($1.memory, $1.id) }
    }

    /// The simulator's own launchd is started with a path inside the folder of its device.
    static func deviceID(_ argument: String) -> String? {
        guard let r = argument.range(of: "/CoreSimulator/Devices/") else { return nil }
        let id = String(argument[r.upperBound...].prefix(36))
        // It becomes an argument of a command, so only a real identifier passes.
        return UUID(uuidString: id) == nil ? nil : id
    }

    /// Asks everything to close politely; a simulator is shut down by its own tool.
    public static func stop(_ list: [Leftover]) -> [ProcInfo] {
        var asked: [ProcInfo] = []
        for l in list {
            if case .simulator(let udid) = l.kind {
                guard Killer.isAlive(l.procs[0]) else { continue }
                _ = Shell.run("/usr/bin/xcrun", ["simctl", "shutdown", udid], timeout: 60)
                asked.append(l.procs[0])
            } else {
                for p in l.procs where (try? Killer.send(.terminate, to: p)) != nil { asked.append(p) }
            }
        }
        return asked
    }
}

/// A request not to let the Mac fall asleep.
public struct Awake: Sendable, Equatable {
    public let pid: Int32
    public let since: Date

    private static let kinds: Set<String> = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "PreventSystemSleep", "NoIdleSleepAssertion", "NoDisplaySleepAssertion"]

    /// The oldest request of each process.
    public static func list() -> [Awake] {
        var raw: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&raw) == kIOReturnSuccess, let all = raw?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return [] }
        var oldest: [Int32: Date] = [:]
        for (pid, requests) in all {
            for r in requests {
                guard kinds.contains(r["AssertType"] as? String ?? ""), (r["AssertLevel"] as? NSNumber)?.intValue != 0,
                      let since = r["AssertStartWhen"] as? Date else { continue }
                // Sound is played by a system process on behalf of the program.
                let owner = (r["AssertionOnBehalfOfPID"] as? NSNumber)?.int32Value ?? pid.int32Value
                oldest[owner] = min(oldest[owner] ?? since, since)
            }
        }
        return oldest.map { Awake(pid: $0.key, since: $0.value) }.sorted { ($0.since, $0.pid) < ($1.since, $1.pid) }
    }
}

/// What is looked up now and then, only while somebody looks at the answer.
public struct Scan: Sendable {
    public var leftovers: [Leftover] = []
    public var awake: [Awake] = []
    public init() {}

    public static func take(_ procs: [ProcInfo], ages: Leftovers.Ages = .normal) -> Scan {
        var s = Scan()
        // Without this list a service that macOS keeps running would look forgotten, so no answer means no search.
        let managed = Shell.run("/bin/launchctl", ["list"])
        if managed.status == 0 {
            s.leftovers = Leftovers.find(procs, ports: Ports.listening(), managed: Parsing.launchctl(managed.out), ages: ages)
        }
        s.awake = Awake.list()
        return s
    }
}
