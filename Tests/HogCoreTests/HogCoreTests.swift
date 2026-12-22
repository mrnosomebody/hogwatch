import CSys
import XCTest
@testable import HogCore

final class ParsingTests: XCTestCase {
    func testCpuTime() {
        XCTAssertEqual(Parsing.cpuTime("1:02.50"), 62_500_000_000)
        XCTAssertEqual(Parsing.cpuTime("2:00:01"), 7_201_000_000_000)
        XCTAssertEqual(Parsing.cpuTime("1-00:00:00"), 86_400_000_000_000)
        XCTAssertNil(Parsing.cpuTime("x"))
    }

    func testNettopNamesWithDotsAndCommas() {
        let r = Parsing.nettop(",bytes_in,bytes_out,\nlaunchd.1,0,5,\ncom.apple.We.42,100,200,\na,b.7,1,2,\n")
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[42]?.rx, 100)
        XCTAssertEqual(r[42]?.tx, 200)
        XCTAssertEqual(r[7]?.tx, 2)
    }

    func testLsof() {
        let r = Parsing.lsof("p10\ncnode\nLme\nf20\nn*:3000\nf21\nn*:3000\nf22\nn[::1]:80\np11\ncpg\nLme\nf1\nn127.0.0.1:5432\n")
        XCTAssertEqual(r.map(\.port), [80, 3000, 5432])
        XCTAssertEqual(r[0].address, "[::1]")
        XCTAssertEqual(r[2].command, "pg")
    }

    func testGpuCreator() {
        XCTAssertEqual(Registry.creatorPid("pid 123, WindowServer"), 123)
        XCTAssertNil(Registry.creatorPid("WindowServer"))
    }

    func testFormat() {
        XCTAssertEqual(Format.bytes(0), "0 Б")
        XCTAssertEqual(Format.bytes(1536 * 1024 * 1024), "1,50 ГБ")
        XCTAssertEqual(Format.percent(12.34), "12,3%")
        XCTAssertEqual(Format.duration(90061), "1 д 1 ч")
    }
}

final class GroupingTests: XCTestCase {
    func proc(_ pid: Int32, _ path: String, cpu: Double = 0, memory: UInt64 = 0) -> ProcInfo {
        var p = ProcInfo(pid: pid, startUs: UInt64(pid))
        p.path = path
        p.name = (path as NSString).lastPathComponent
        p.appPath = Grouping.appPath(of: path)
        p.cpu = cpu
        p.memory = memory
        return p
    }

    func testAppPath() {
        XCTAssertEqual(Grouping.appPath(of: "/Applications/Chrome.app/Contents/Frameworks/F.framework/Helpers/H.app/Contents/MacOS/H"), "/Applications/Chrome.app")
        XCTAssertNil(Grouping.appPath(of: "/bin/zsh"))
        // Killing Xcode must not take git and simulators with it.
        XCTAssertNil(Grouping.appPath(of: "/Applications/Xcode.app/Contents/Developer/usr/bin/git"))
        XCTAssertEqual(Grouping.appPath(of: "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app/Contents/MacOS/Simulator"),
                       "/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app")
    }

    func testGroupSumsHelpersAndFindsMain() {
        let rows = Grouping.rows([
            proc(5, "/Applications/A.app/Contents/Frameworks/A Helper.app/Contents/MacOS/A Helper", cpu: 30, memory: 10),
            proc(9, "/Applications/A.app/Contents/MacOS/A", cpu: 1, memory: 5),
            proc(7, "/bin/zsh", cpu: 20),
        ], grouped: true)
        let sorted = Grouping.sort(rows, by: .cpu, descending: true)
        XCTAssertEqual(sorted.map(\.name), ["A", "zsh"])
        XCTAssertEqual(sorted[0].main.pid, 9)
        XCTAssertEqual(sorted[0].cpu, 31)
        XCTAssertEqual(sorted[0].memory, 15)
    }

    func testSortDirections() {
        let rows = Grouping.rows([proc(1, "/b", memory: 1), proc(2, "/a", memory: 2)], grouped: false)
        XCTAssertEqual(Grouping.sort(rows, by: .memory, descending: true).map(\.name), ["a", "b"])
        XCTAssertEqual(Grouping.sort(rows, by: .name, descending: true).map(\.name), ["b", "a"])
        XCTAssertEqual(Grouping.sort(rows, by: .name, descending: false).map(\.name), ["a", "b"])
    }

    func testInterpreterNames() {
        XCTAssertEqual(Grouping.displayName(program: "node", args: ["node", "--inspect", "/x/next"]), "node: next")
        XCTAssertEqual(Grouping.displayName(program: "Python", args: ["python3", "-m", "http.server"]), "Python: http.server")
        XCTAssertEqual(Grouping.displayName(program: "zsh", args: ["-zsh"]), "zsh")
        XCTAssertEqual(Grouping.displayName(program: "sh", args: ["sh", "-c", "secret"]), "sh")
    }
}

/// Against the real machine.
final class LiveTests: XCTestCase {
    private func start(_ tool: String, _ args: [String]) throws -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        return p
    }

    private func find(_ pid: Int32) -> ProcInfo? { Sampler().sample().procs.first { $0.pid == pid } }

    func testBusyProcessShowsOneCore() throws {
        let busy = try start("/usr/bin/yes", [])
        defer { busy.terminate() }
        let sampler = Sampler()
        Thread.sleep(forTimeInterval: 0.5)
        _ = sampler.sample()
        Thread.sleep(forTimeInterval: 2)
        let snap = sampler.sample()
        let me = try XCTUnwrap(snap.procs.first { $0.pid == busy.processIdentifier })
        XCTAssertEqual(me.name, "yes")
        XCTAssertGreaterThan(me.cpu, 50)
        XCTAssertLessThan(me.cpu, 115)
        XCTAssertGreaterThan(me.memory, 0)
        XCTAssertGreaterThan(snap.system.cpu, 1)
        XCTAssertGreaterThan(snap.system.memory.used, 1 << 28)
        XCTAssertLessThan(snap.system.memory.used, snap.system.memory.total)
        XCTAssertFalse(snap.system.volumes.isEmpty)
        // Processes of root are seen too, with memory and processor from ps.
        let launchd = try XCTUnwrap(snap.procs.first { $0.pid == 1 })
        XCTAssertGreaterThan(launchd.memory, 0)
        print("LIVE procs=\(snap.procs.count) limited=\(snap.procs.filter(\.limited).count) gpu=\(String(describing: snap.system.gpu)) gpuClients=\(Registry.gpuTimes().count) temp=\(String(describing: snap.system.cpuTemp)) fans=\(snap.system.fans)")
    }

    func testSampleIsCheap() {
        // Processor time of this process and its children, not the clock.
        func spent() -> Double {
            [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
                var r = rusage()
                getrusage(who, &r)
                return sum + Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
            }
        }
        for full in [true, false] {
            let sampler = Sampler()
            _ = sampler.sample(full: full)
            let t = spent()
            for _ in 0..<10 { _ = sampler.sample(full: full) }
            let each = (spent() - t) / 10
            print("LIVE cost full=\(full) ms=\(String(format: "%.1f", each * 1000))")
            // Every 10 seconds in the background: 50 ms is half a percent of one core.
            XCTAssertLessThan(each, full ? 0.2 : 0.05)
        }
    }

    func testNetworkPerProcessIsRead() {
        let text = Shell.run("/usr/bin/nettop", ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]).out
        print("LIVE nettop:\n\(text.prefix(300))")
        XCTAssertFalse(Parsing.nettop(text).isEmpty)
    }

    func testTerminateAndKill() throws {
        for signal in [Signal.terminate, .kill] {
            let p = try start("/bin/sleep", ["60"])
            let info = try XCTUnwrap(find(p.processIdentifier))
            try Killer.send(signal, to: info)
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, signal.rawValue)
            XCTAssertFalse(Killer.isAlive(info))
            XCTAssertThrowsError(try Killer.send(signal, to: info)) { XCTAssertEqual($0 as? KillError, .gone) }
        }
    }

    func testPauseAndResume() throws {
        let p = try start("/bin/sleep", ["60"])
        defer { p.terminate() }
        let info = try XCTUnwrap(find(p.processIdentifier))
        try Killer.send(.pause, to: info)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(find(p.processIdentifier)?.stopped, true)
        try Killer.send(.resume, to: info)
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertEqual(find(p.processIdentifier)?.stopped, false)
    }

    func testTameAndRelease() throws {
        let p = try start("/bin/sleep", ["60"])
        defer { p.terminate() }
        let info = try XCTUnwrap(find(p.processIdentifier))
        XCTAssertFalse(info.tamed)
        try Killer.tame(info, true)
        XCTAssertEqual(find(p.processIdentifier)?.tamed, true)
        try Killer.tame(info, false)
        XCTAssertEqual(find(p.processIdentifier)?.tamed, false)
        XCTAssertFalse(Killer.canFreeze(ProcInfo(pid: 1, uid: 0)))
        for (path, can) in [("/System/Applications/TextEdit.app/Contents/MacOS/TextEdit", true), ("/Applications/A.app/Contents/MacOS/A", true),
                            ("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder", false), ("/usr/libexec/lsd", false)] {
            var p = ProcInfo(pid: 4242, uid: getuid())
            p.path = path
            XCTAssertEqual(Killer.canFreeze(p), can, path)
        }
    }

    func testReusedPidIsNotKilled() throws {
        let p = try start("/bin/sleep", ["60"])
        defer { p.terminate() }
        var other = try XCTUnwrap(find(p.processIdentifier))
        other.startUs -= 1
        XCTAssertThrowsError(try Killer.send(.kill, to: other)) { XCTAssertEqual($0 as? KillError, .gone) }
        XCTAssertTrue(p.isRunning)
    }

    func testSystemAndOwnProcessAreProtected() throws {
        XCTAssertThrowsError(try Killer.send(.kill, to: ProcInfo(pid: 1, uid: 0)))
        XCTAssertNotNil(Killer.forbidden(ProcInfo(pid: getpid())))
        let snap = Sampler().sample()
        let root = try XCTUnwrap(snap.procs.first { $0.uid == 0 && $0.pid > 1 })
        XCTAssertNotNil(Killer.warning(root))
        guard getuid() != 0 else { return }
        // Signal 19 (continue) changes nothing even if it were let through.
        XCTAssertThrowsError(try Killer.send(.resume, to: root)) { XCTAssertEqual($0 as? KillError, .needsAdmin) }
    }

    /// The line that runs as root, tried here without root on an own process.
    func testAdminCommandChecksStartTime() throws {
        let p = try start("/bin/sleep", ["60"])
        let started = try XCTUnwrap(Killer.started(p.processIdentifier))
        XCTAssertEqual(Shell.run("/bin/sh", ["-c", Killer.adminCommand(.kill, [(p.processIdentifier, "Mon Jan 1 00:00:00 2001")])]).status, 0)
        XCTAssertTrue(p.isRunning)
        _ = Shell.run("/bin/sh", ["-c", Killer.adminCommand(.kill, [(p.processIdentifier, started)])])
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 9)
    }
}

final class BlackBoxTests: XCTestCase {
    private func row(_ name: String, cpu: Double, memory: UInt64) -> Row {
        var p = ProcInfo(pid: 10)
        p.cpu = cpu
        p.memory = memory
        return Row(id: name, name: name, main: p, procs: [p], isGroup: false)
    }

    private func system(_ cpu: Double) -> SystemInfo {
        var s = SystemInfo()
        s.cpu = cpu
        s.memory.total = 100
        s.memory.app = 50
        return s
    }

    func testRemembersCulpritsAndSurvivesRestart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("hog-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let box = BlackBox(folder: folder, now: start)
        for i in 0..<30 {
            let rows = (1...8).map { row("p\($0)", cpu: Double($0), memory: UInt64(9 - $0) << 30) } + [row("hog", cpu: i == 12 ? 350 : 0, memory: 1)]
            box.add(rows, system: system(i == 12 ? 95 : 10), at: start.addingTimeInterval(Double(i) * 10))
            if i == 10 { box.save() }
        }
        box.save()
        let end = start.addingTimeInterval(300)
        for b in [box, BlackBox(folder: folder, now: end)] {
            let m = try XCTUnwrap(b.moment(at: start.addingTimeInterval(121)))
            XCTAssertEqual(m.cpu, 95)
            XCTAssertEqual(m.memory, 50)
            XCTAssertEqual(m.byCpu.map(\.name), ["hog", "p8", "p7", "p6", "p5"])
            XCTAssertEqual(m.byCpu[0].value, 350, accuracy: 0.1)
            XCTAssertEqual(m.byMemory.map(\.name), ["p1", "p2", "p3"])
            XCTAssertEqual(m.byMemory[0].value, Double(8 << 30))
            let points = b.series(from: start, to: end, count: 10)
            XCTAssertEqual(points[4]?.cpu, 95)
            XCTAssertEqual(points.compactMap { $0 }.count, 10)
        }
        // A day later nothing of it is left, in memory and on disk.
        XCTAssertTrue(BlackBox(folder: folder, now: end.addingTimeInterval(90000)).isEmpty)
        XCTAssertTrue(BlackBox(folder: folder, now: end).isEmpty)
    }

    func testStaysSmall() {
        let box = BlackBox(folder: nil)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for i in 0..<9000 { box.add([row("a", cpu: 1, memory: 1 << 30)], system: system(1), at: start.addingTimeInterval(Double(i) * 10)) }
        XCTAssertNil(box.moment(at: start))
        XCTAssertNotNil(box.moment(at: start.addingTimeInterval(89990)))
    }
}

final class FnTapTests: XCTestCase {
    func testTapSwitchesAndCombinationsDoNot() {
        var t = FnTap()
        t.down(at: 10)
        XCTAssertTrue(t.up(at: 10.1, sinceOtherInput: 5))
        t.down(at: 20)
        XCTAssertFalse(t.up(at: 20.2, sinceOtherInput: 0.1), "Fn+F5")
        t.down(at: 30)
        XCTAssertFalse(t.up(at: 31, sinceOtherInput: 50), "held")
        t.down(at: 40)
        t.cancel()
        XCTAssertFalse(t.up(at: 40.1, sinceOtherInput: 50), "Fn+Shift")
        XCTAssertFalse(t.up(at: 50, sinceOtherInput: 50), "no press seen")
        // Typing just before the tap is not a combination.
        t.down(at: 60)
        XCTAssertTrue(t.up(at: 60.08, sinceOtherInput: 0.15))
    }
}

final class WatchdogTests: XCTestCase {
    private func proc(cpu: Double = 0, memory: UInt64 = 0) -> ProcInfo {
        var p = ProcInfo(pid: 77, startUs: 5)
        p.name = "x"
        p.cpu = cpu
        p.memory = memory
        return p
    }

    func testBusyCoreIsReportedOnceAndOnlyWhenConstant() {
        let dog = Watchdog()
        let t = Date()
        var alerts = 0
        for i in 0..<200 { alerts += dog.check([proc(cpu: i == 50 ? 10 : 99)], at: t.addingTimeInterval(Double(i) * 10)).count }
        XCTAssertEqual(alerts, 1)
        let quiet = Watchdog()
        for i in 0..<300 { XCTAssertTrue(quiet.check([proc(cpu: i % 30 == 0 ? 10 : 99)], at: t.addingTimeInterval(Double(i) * 10)).isEmpty) }
    }

    func testLeakNeedsAnHourOfGrowth() {
        let t = Date()
        func run(_ size: (Int) -> UInt64) -> [Watchdog.Alert] {
            let dog = Watchdog()
            return (0..<12).flatMap { dog.check([proc(memory: size($0) << 20)], at: t.addingTimeInterval(Double($0) * 600)) }
        }
        let leak = run { UInt64(1000 + $0 * 300) }
        XCTAssertEqual(leak.count, 1)
        XCTAssertEqual(leak.first?.trouble, .leaking(grownBy: 1800 << 20, hours: 1))
        XCTAssertTrue(run { _ in 8000 }.isEmpty)
        XCTAssertTrue(run { UInt64($0 % 2 == 0 ? 1000 : 4000) }.isEmpty)
    }
}

/// Against a small engine of our own that speaks the same language over a unix socket.
final class DockerTests: XCTestCase {
    private var path = "", fd: Int32 = -1
    private var asked: [String] = []
    private let lock = NSLock()

    override func setUp() {
        path = "/tmp/hog-\(getpid())-\(Int.random(in: 0..<100_000)).sock"
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let bound = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(bound, 0)
        listen(fd, 8)
        let server = fd
        let start = Date()
        Thread.detachNewThread { [self] in
            while true {
                let c = accept(server, nil, nil)
                if c < 0 { return }
                var buf = [UInt8](repeating: 0, count: 4096)
                let n = max(0, recv(c, &buf, buf.count, 0))
                let line = String(decoding: buf[0..<n], as: UTF8.self).components(separatedBy: " HTTP/")[0]
                lock.withLock { asked.append(line) }
                var status = "200 OK", body = "OK"
                if line == "GET /containers/json" {
                    body = #"[{"Id":"aa11","Names":["/web"],"Image":"nginx","State":"running","Labels":{"com.docker.compose.project":"shop"}},"#
                        + #"{"Id":"bb22","Names":["/db"],"Image":"postgres","State":"running","Labels":{}},{"Id":"../evil","Names":["/x"]}]"#
                } else if line.contains("/stats") {
                    // "db" keeps two cores busy, "web" does nothing.
                    let ns = line.contains("bb22") ? Int(Date().timeIntervalSince(start) * 2e9) : 5
                    body = #"{"cpu_stats":{"cpu_usage":{"total_usage":\#(ns)}},"memory_stats":{"usage":3000,"stats":{"inactive_file":1000}}}"#
                } else if line.contains("aa11/stop") { (status, body) = ("204 No Content", "") }
                else if line.contains("bb22/restart") { (status, body) = ("500 Internal Server Error", #"{"message":"port is busy"}"#) }
                let answer = Array("HTTP/1.0 \(status)\r\nContent-Type: application/json\r\n\r\n\(body)".utf8)
                _ = send(c, answer, answer.count, 0)
                close(c)
            }
        }
    }

    override func tearDown() {
        close(fd)
        unlink(path)
    }

    func testFindsTheHungryContainer() throws {
        let docker = Docker(socket: path)
        XCTAssertEqual(docker.sample()?.count, 2)
        Thread.sleep(forTimeInterval: 0.5)
        let list = try XCTUnwrap(docker.sample())
        XCTAssertEqual(list.map(\.name), ["db", "web"], "an id that is not an id is dropped")
        XCTAssertEqual(list[0].cpu, 200, accuracy: 30)
        XCTAssertEqual(list[0].memory, 2000)
        XCTAssertEqual(list[1].project, "shop")
        XCTAssertEqual(list[1].cpu, 0, accuracy: 0.1)
    }

    func testStopAndErrors() throws {
        let docker = Docker(socket: path)
        let list = try XCTUnwrap(docker.sample())
        let web = try XCTUnwrap(list.first { $0.name == "web" }), db = try XCTUnwrap(list.first { $0.name == "db" })
        try docker.perform(.stop, on: web)
        XCTAssertTrue(lock.withLock { asked }.contains("POST /containers/aa11/stop"))
        XCTAssertThrowsError(try docker.perform(.restart, on: db)) { XCTAssertEqual($0 as? KillError, .failed("port is busy")) }
    }

    func testSilentEngine() {
        XCTAssertNil(Docker(socket: "/tmp/no-such.sock").sample())
        XCTAssertNil(Docker(socket: nil).sample())
    }
}

final class LeftoverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func proc(_ pid: Int32, _ ppid: Int32, _ path: String, hours: Double = 24, cpu: Double = 0) -> ProcInfo {
        var p = ProcInfo(pid: pid, ppid: ppid, uid: 501, startUs: UInt64((now.timeIntervalSince1970 - hours * 3600) * 1e6) + UInt64(pid))
        p.path = path
        p.name = (path as NSString).lastPathComponent
        p.appPath = Grouping.appPath(of: path)
        p.memory = 100 << 20
        p.cpu = cpu
        return p
    }

    private func find(_ procs: [ProcInfo], ports: [Int32: Int] = [:], managed: Set<Int32> = []) -> [Leftover] {
        let list = ports.map { PortInfo(pid: $0.key, command: "", user: "me", address: "*", port: $0.value) }
        return Leftovers.find(procs, ports: list, managed: managed, now: now, me: 501, arguments: { _ in [] }, folder: { _ in "/Users/me/shop" })
    }

    private var terminal: [ProcInfo] {
        [proc(100, 1, "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal", hours: 50), proc(101, 100, "/usr/bin/login", hours: 50), proc(102, 101, "/bin/zsh", hours: 50)]
    }

    func testServerOfYesterdayWithEverythingAround() throws {
        // npm, its shell, the server and the server's helper are one thing.
        let procs = terminal + [proc(110, 102, "/opt/homebrew/bin/node"), proc(111, 110, "/bin/sh"), proc(112, 111, "/opt/homebrew/bin/node"), proc(113, 112, "/x/esbuild")]
        let r = find(procs, ports: [112: 3000], managed: [100])
        XCTAssertEqual(r.count, 1)
        let l = try XCTUnwrap(r.first)
        XCTAssertEqual(l.kind, .server)
        XCTAssertEqual(l.procs.map(\.pid), [110, 111, 112, 113])
        XCTAssertEqual(l.ports, [3000])
        XCTAssertEqual(l.folder, "/Users/me/shop")
        XCTAssertEqual(l.memory, 400 << 20)
    }

    func testLeavesAloneWhatIsInUse() {
        let node = "/opt/homebrew/bin/node"
        XCTAssertTrue(find(terminal + [proc(110, 102, node, hours: 5)], ports: [110: 3000]).isEmpty, "started today")
        XCTAssertTrue(find(terminal + [proc(110, 102, node, cpu: 20)], ports: [110: 3000]).isEmpty, "working")
        XCTAssertTrue(find(terminal + [proc(110, 102, node)]).isEmpty, "a tool in an open terminal without a port")
        XCTAssertTrue(find([proc(110, 1, node)], managed: [110]).isEmpty, "a service of launchd")
        XCTAssertTrue(find([proc(109, 1, "/bin/sh", hours: 30), proc(110, 109, node)], ports: [110: 5678], managed: [109]).isEmpty, "a service started by a script")
        XCTAssertTrue(find([proc(50, 1, "/Applications/Code.app/Contents/MacOS/Code", hours: 30), proc(110, 50, node)], ports: [110: 9000]).isEmpty, "a part of the editor")
        XCTAssertTrue(find([proc(110, 1, "/Applications/Figma.app/Contents/node")]).isEmpty, "a tool inside a program")
        XCTAssertTrue(find(terminal + [proc(110, 102, node), proc(111, 110, "/x/Electron.app/Contents/MacOS/Electron")], ports: [110: 3000]).isEmpty, "a program under development")
        var agent = proc(110, 1, node)
        agent.name = "node: claude"
        XCTAssertTrue(find([agent]).isEmpty, "an assistant")
        var other = proc(110, 1, node)
        other.uid = 0
        XCTAssertTrue(find([other]).isEmpty, "not ours")
    }

    func testOrphan() {
        XCTAssertEqual(find([proc(110, 1, "/usr/bin/java", hours: 3)]).first?.kind, .orphan)
        XCTAssertTrue(find([proc(110, 1, "/usr/bin/java", hours: 1)]).isEmpty)
        XCTAssertNil(Leftovers.deviceID("/x/CoreSimulator/Devices/not-a-device; rm -rf"))
        XCTAssertEqual(Leftovers.deviceID("/Users/me/Library/Developer/CoreSimulator/Devices/0F1E2D3C-0000-4000-8000-0123456789AB/data/x.plist"), "0F1E2D3C-0000-4000-8000-0123456789AB")
        XCTAssertEqual(Parsing.launchctl("PID\tStatus\tLabel\n-\t0\tcom.a\n512\t0\tcom.b\n"), [512])
    }

    /// The real thing: an orphan with a port is found, and closed together with its child.
    func testFindsAndStopsRealOrphan() throws {
        let port = 38211
        _ = Shell.run("/bin/sh", ["-c", "cd /private/tmp; /usr/bin/python3 -m http.server \(port) --bind 127.0.0.1 </dev/null >/dev/null 2>&1 &"])
        let sampler = Sampler()
        var mine: Leftover?
        for _ in 0..<40 where mine == nil {
            Thread.sleep(forTimeInterval: 0.25)
            mine = Scan.take(sampler.sample(full: false).procs, ages: .none).leftovers.first { $0.ports.contains(port) }
        }
        let l = try XCTUnwrap(mine)
        XCTAssertEqual(l.kind, .orphan)
        XCTAssertEqual(l.folder, "/private/tmp")
        let asked = Leftovers.stop([l])
        for _ in 0..<40 where asked.contains(where: Killer.isAlive) { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertFalse(Killer.isAlive(l.procs[0]))
    }

    func testSeesWhoForbidsSleep() throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        p.arguments = ["-i"]
        try p.run()
        defer { p.terminate() }
        Thread.sleep(forTimeInterval: 1)
        let a = try XCTUnwrap(Awake.list().first { $0.pid == p.processIdentifier })
        XCTAssertLessThan(abs(a.since.timeIntervalSinceNow), 30)
    }

    func testScanIsCheap() {
        let procs = Sampler().sample(full: false).procs
        func spent() -> Double {
            [RUSAGE_SELF, RUSAGE_CHILDREN].reduce(0) { sum, who in
                var r = rusage()
                getrusage(who, &r)
                return sum + Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
            }
        }
        let t = spent()
        for _ in 0..<5 { _ = Scan.take(procs) }
        let each = (spent() - t) / 5
        print("LIVE cost scan ms=\(String(format: "%.1f", each * 1000))")
        // Every thirty seconds and only on the screen.
        XCTAssertLessThan(each, 0.3)
    }
}

final class AdvisorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func app(_ name: String, path: String? = nil, memory: UInt64 = 0) -> Row {
        var p = ProcInfo(pid: 4242, uid: getuid(), startUs: 1)
        p.path = path ?? "/Applications/\(name).app/Contents/MacOS/\(name)"
        p.appPath = Grouping.appPath(of: p.path)
        p.name = name
        p.memory = memory
        return Row(id: name, name: name, main: p, procs: [p], isGroup: p.appPath != nil)
    }

    private func streaks(_ load: (Int) -> Double, _ count: Int = 120) -> [BlackBox.Streak] {
        let box = BlackBox(folder: nil)
        for i in 0..<count {
            var p = ProcInfo(pid: 9)
            p.cpu = load(i)
            box.add([Row(id: "hog", name: "hog", main: p, procs: [p], isGroup: false)], system: SystemInfo(), at: now.addingTimeInterval(Double(i - count + 1) * 10))
        }
        return box.streaks(now: now)
    }

    func testStreak() throws {
        let long = try XCTUnwrap(streaks { $0 >= 59 ? 200 : 5 }.first)
        XCTAssertEqual(long.minutes, 10, accuracy: 0.01)
        XCTAssertEqual(long.cpu, 200, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(streaks { $0 == 100 ? 0 : 200 }.first).minutes, 119.0 / 6, accuracy: 0.01, "one quiet moment is not a break")
        XCTAssertEqual(try XCTUnwrap(streaks { (90..<100).contains($0) ? 0 : 200 }.first).minutes, 19.0 / 6, accuracy: 0.01)
        XCTAssertTrue(streaks { _ in 10 }.isEmpty)
    }

    func testTotals() throws {
        let box = BlackBox(folder: nil)
        for i in 0..<360 {
            var a = ProcInfo(pid: 8), b = ProcInfo(pid: 9)
            a.cpu = 50
            b.cpu = 200
            box.add([Row(id: "a", name: "a", main: a, procs: [a], isGroup: false), Row(id: "b", name: "b", main: b, procs: [b], isGroup: false)],
                    system: SystemInfo(), at: now.addingTimeInterval(Double(i) * 10))
        }
        let t = try XCTUnwrap(box.totals(5))
        XCTAssertEqual(t.since, now)
        XCTAssertEqual(t.programs.map(\.name), ["b", "a"])
        XCTAssertEqual(t.programs[0].seconds, 7200, accuracy: 1)
    }

    func testQuietMacGetsNoAdvice() {
        XCTAssertTrue(Advisor.findings(groups: [app("Chrome", memory: 8 << 30)], system: SystemInfo(), streaks: [.init(name: "Chrome", minutes: 1, cpu: 300), .init(name: "Chrome", minutes: 5, cpu: 90)], scan: Scan(), now: now).isEmpty)
    }

    func testNamesTheCulprits() throws {
        var s = SystemInfo()
        s.cores = [Double](repeating: 0, count: 10)
        s.memory.pressure = 2
        s.volumes = [VolumeInfo(name: "Mac", path: "/", total: 500_000_000_000, available: 9_000_000_000)]
        var scan = Scan()
        scan.awake = [Awake(pid: 4242, since: now.addingTimeInterval(-5 * 3600))]
        let groups = [app("Chrome", memory: 8 << 30), app("Small", memory: 1 << 20), app("mds_stores", path: "/System/Library/x/mds_stores", memory: 9 << 30)]
        let busy: [BlackBox.Streak] = [.init(name: "Chrome", minutes: 12, cpu: 210), .init(name: "mds_stores", minutes: 12, cpu: 160)]
        let r = Advisor.findings(groups: groups, system: s, streaks: busy, scan: scan, now: now)
        XCTAssertEqual(r.map(\.kind), [.memory, .hog, .hog, .disk, .awake])
        XCTAssertEqual(r[0].rows.map(\.name), ["Chrome"])
        XCTAssertEqual(r[1].title, "Chrome грузит процессор уже 12 мин")
        XCTAssertTrue(r[1].detail.contains("2,1 ядра из 10"), r[1].detail)
        XCTAssertEqual(r[1].rows.count, 1)
        // A part of macOS is explained, not offered for closing.
        XCTAssertTrue(r[2].detail.contains("Spotlight"))
        XCTAssertTrue(r[2].rows.isEmpty)
        XCTAssertEqual(r[4].title, "Chrome не даёт Mac уснуть уже 5 ч 0 мин")
        XCTAssertEqual(Advisor.findings(groups: groups, system: s, streaks: busy, scan: scan, ignored: ["hog:Chrome", "awake:Chrome"], now: now).count, 3)
    }
}

final class ExplainTests: XCTestCase {
    private func row(_ name: String, _ path: String) -> Row {
        var p = ProcInfo(pid: 7)
        p.name = name
        p.path = path
        p.appPath = Grouping.appPath(of: path)
        return Row(id: name, name: name, main: p, procs: [p], isGroup: p.appPath != nil)
    }

    func testPlainWords() {
        XCTAssertEqual(Explain.about("mds_stores"), "поиск Spotlight, записывает файлы в базу")
        XCTAssertEqual(Explain.about("node: vite"), "сервер разработки сайта")
        XCTAssertEqual(Explain.about("python3.12: train.py"), "программа на Python")
        XCTAssertEqual(Explain.about("Firefox GPU Helper"), "рисует окна программы")
        XCTAssertNil(Explain.about("qwertyd"))
        XCTAssertEqual(Explain.about(row("qwertyd", "/usr/libexec/qwertyd")), "служба macOS")
        XCTAssertEqual(Explain.about(row("thing", "/opt/homebrew/bin/thing")), "установлено через Homebrew или вручную")
    }

    /// How many of the real processes here get more than a general answer.
    func testKnowsRealProcesses() {
        let rows = Grouping.rows(Sampler().sample(full: false).procs, grouped: true)
        let unknown = rows.filter { Explain.about($0.name) == nil }
        print("LIVE explained \(rows.count - unknown.count) of \(rows.count); unknown: \(Set(unknown.map(\.name)).sorted().joined(separator: ", "))")
        XCTAssertTrue(rows.allSatisfy { !Explain.about($0).isEmpty })
    }

    func testSimulatorIsOneThing() {
        XCTAssertTrue(Grouping.isSimulated("/Library/Developer/CoreSimulator/Volumes/iOS_1/Runtimes/iOS 27.0.simruntime/Contents/Resources/RuntimeRoot/usr/libexec/diagnosticd"))
        XCTAssertTrue(Grouping.isSimulated("/Users/me/Library/Developer/CoreSimulator/Devices/0F/data/Containers/Bundle/Application/1/My.app/My"))
        XCTAssertFalse(Grouping.isSimulated("/usr/libexec/diagnosticd"))
        XCTAssertEqual(Grouping.appName("/Applications/Xcode.app/Contents/Developer/Applications/Simulator.app"), Grouping.simulator)
    }

    func testShortRate() {
        XCTAssertEqual(Format.shortRate(0), "0 КБ/с")
        XCTAssertEqual(Format.shortRate(1.5 * 1024 * 1024), "1,5 МБ/с")
        XCTAssertEqual(Format.shortRate(250 * 1024 * 1024), "250 МБ/с")
        XCTAssertEqual(Format.bytes(36 * 1024 * 1024 * 1024, whole: true), "36 ГБ")
    }

    func testLightMeter() {
        let m = LightMeter()
        _ = m.network()
        Thread.sleep(forTimeInterval: 0.2)
        XCTAssertGreaterThanOrEqual(m.network().down, 0)
        XCTAssertGreaterThan(m.memory(), 1)
    }
}

final class StorageTests: XCTestCase {
    private var home = ""

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent("hog-home-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(atPath: home) }

    private func make(_ path: String, megabytes: Int = 0) throws {
        let full = home + "/" + path
        try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(repeating: 1, count: max(1, megabytes << 20)).write(to: URL(fileURLWithPath: full))
    }

    func testFindsOnlyWhatComesBack() throws {
        try make("code/shop/package.json")
        try make("code/shop/node_modules/a/big", megabytes: 60)
        try make("code/live/package.json")
        try make("code/live/node_modules/a/big", megabytes: 60)
        try make("code/tiny/package.json")
        try make("code/tiny/node_modules/a", megabytes: 1)
        // No package.json: nothing proves that it can be made again.
        try make("photos/node_modules/big", megabytes: 60)
        try make("photos/target/big", megabytes: 60)
        try FileManager.default.createSymbolicLink(atPath: home + "/link", withDestinationPath: home + "/code")
        let s = Storage.projects(home: home, folders: [home + "/code/live/src"])
        XCTAssertEqual(Set(s.items.map(\.title)), ["shop: node_modules", "live: node_modules"])
        XCTAssertNil(s.items.first { $0.title.hasPrefix("shop") }?.busy)
        XCTAssertNotNil(s.items.first { $0.title.hasPrefix("live") }?.busy)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(s.items.first).bytes, 60 << 20)
    }

    func testRemovesOnlyWhatItMay() throws {
        try make("code/shop/package.json")
        try make("code/shop/node_modules/a")
        try make("code/shop/src/a")
        try make("photos/node_modules/a")
        try make("Library/Developer/Xcode/DerivedData/Shop-abc/a")
        try make(".npm/_cacache/a")
        try FileManager.default.createDirectory(atPath: home + "/x", withIntermediateDirectories: true)
        try make("x/package.json")
        try FileManager.default.createSymbolicLink(atPath: home + "/x/node_modules", withDestinationPath: home + "/photos")
        for p in ["code/shop/node_modules", "Library/Developer/Xcode/DerivedData/Shop-abc", ".npm/_cacache"] { XCTAssertTrue(Storage.mayRemove(home + "/" + p, home: home), p) }
        for p in ["code/shop/src", "code/shop", "photos/node_modules", "photos", "x/node_modules", ".npm", "Library/Developer/Xcode/DerivedData", "Library", "code/shop/node_modules/../src", "missing/node_modules"] {
            XCTAssertFalse(Storage.mayRemove(home + "/" + p, home: home), p)
        }
        XCTAssertFalse(Storage.mayRemove("/usr/local", home: home))
        let junk = Junk(kind: .folder, id: home + "/code/shop/node_modules", title: "", detail: "", bytes: 1)
        XCTAssertNil(Storage.remove(junk, toTrash: false, engine: nil, home: home))
        XCTAssertFalse(FileManager.default.fileExists(atPath: junk.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: home + "/code/shop/src/a"))
        XCTAssertNotNil(Storage.remove(junk, toTrash: false, engine: nil, home: home), "already gone")
    }

    func testCaches() throws {
        try make("Library/Developer/Xcode/DerivedData/My-Shop-abcdef/a", megabytes: 60)
        try make(".npm/_cacache/a", megabytes: 70)
        let s = Storage.caches(home: home)
        XCTAssertEqual(s.items.map(\.title), ["npm", "Сборки Xcode: My-Shop"])
    }

    func testSimulators() {
        let now = ISO8601DateFormatter().date(from: "2026-12-22T00:00:00Z")!
        func device(_ n: Int, _ rest: String) -> String { "{\"udid\":\"0F1E2D3C-0000-4000-8000-00000000000\(n)\",\"name\":\"d\(n)\",\"dataPathSize\":900000000,\(rest)}" }
        let json = "{\"devices\":{\"r\":[" + [
            device(1, "\"state\":\"Shutdown\",\"isAvailable\":true,\"lastBootedAt\":\"2026-12-20T00:00:00Z\""),
            device(2, "\"state\":\"Shutdown\",\"isAvailable\":true,\"lastBootedAt\":\"2026-08-20T00:00:00Z\""),
            device(3, "\"state\":\"Shutdown\",\"isAvailable\":false,\"lastBootedAt\":\"2026-12-20T00:00:00Z\""),
            device(4, "\"state\":\"Booted\",\"isAvailable\":true"),
        ].joined(separator: ",") + "]}}"
        XCTAssertEqual(Set(Storage.parseDevices(Data(json.utf8), now: now).map(\.title)), ["d2", "d3"])
        let runtime = "{\"0F1E2D3C-0000-4000-8000-000000000001\":{\"deletable\":true,\"sizeBytes\":8000000000,\"version\":\"26.1\",\"runtimeIdentifier\":\"com.apple.CoreSimulator.SimRuntime.iOS-26-1\"}}"
        let id = "com.apple.CoreSimulator.SimRuntime.iOS-26-1"
        XCTAssertEqual(Storage.parseRuntimes(Data(runtime.utf8), booted: []).first?.title, "iOS 26.1")
        XCTAssertNil(Storage.parseRuntimes(Data(runtime.utf8), booted: []).first?.busy)
        XCTAssertNotNil(Storage.parseRuntimes(Data(runtime.utf8), booted: [id]).first?.busy)
        XCTAssertNotNil(Storage.parseRuntimes(Data(runtime.utf8), booted: nil).first?.busy)
        XCTAssertEqual(Storage.booted(Data(json.utf8)), ["r"])
    }

    func testDockerSpace() throws {
        let json = "{\"Images\":[{\"Containers\":0,\"Size\":1000,\"SharedSize\":300},{\"Containers\":2,\"Size\":5000,\"SharedSize\":0}],\"BuildCache\":[{\"Size\":50,\"InUse\":false,\"Shared\":false},{\"Size\":70,\"InUse\":true}]}"
        let u = try XCTUnwrap(Docker.parseDiskUse(Data(json.utf8)))
        XCTAssertEqual(u.images, 700)
        XCTAssertEqual(u.cache, 50)
    }

    func testRealSimctlAnswers() {
        let s = Storage.simulators()
        print("LIVE simulators: \(s.items.count), \(Format.bytes(Double(s.bytes), base: 1000)), first: \(s.items.first?.title ?? "none")")
        XCTAssertFalse(Simctl.run(["runtime", "list", "-j"]).out.isEmpty)
    }
}

final class NetLogTests: XCTestCase {
    func testDay() {
        let log = NetLog(), end = Date(timeIntervalSince1970: 1_800_000_000), steps = 86400 * 2 / 3
        for n in 0..<steps {
            // One short burst twenty hours ago and one ten minutes ago.
            let ago = Double(steps - 1 - n) * 3, burst = ago == 72000 ? 5000.0 : (ago == 600 ? 700 : 1)
            log.add(down: burst, up: 2, seconds: 3, at: end.addingTimeInterval(-ago))
        }
        for span in NetLog.Span.allCases {
            let p = log.points(span, now: end)
            XCTAssertLessThanOrEqual(p.count, 121)
            XCTAssertGreaterThan(p.count, 15)
            XCTAssertGreaterThanOrEqual(p[0].at, end.addingTimeInterval(-Double(span.rawValue)))
            XCTAssertEqual(p.map(\.at), p.map(\.at).sorted())
        }
        XCTAssertEqual(log.points(.day, now: end).map(\.down).max(), 5000)
        XCTAssertEqual(log.points(.hour, now: end).map(\.down).max(), 700)
        XCTAssertEqual(log.points(.five, now: end).map(\.down).max(), 1)
        XCTAssertEqual(log.sent, Double(steps) * 6)
        XCTAssertGreaterThan(log.points(.hour, now: end)[0].at.timeIntervalSince(end), -3600.1)
        XCTAssertLessThan(log.points(.hour, now: end)[0].at.timeIntervalSince(end), -3500)
    }

    func testEmpty() { XCTAssertTrue(NetLog().points(.day).isEmpty) }

    func testConnection() {
        XCTAssertEqual(Connection.title("en0", "IEEE80211"), "Wi-Fi")
        XCTAssertEqual(Connection.title("en7", "Ethernet"), "Кабель")
        XCTAssertEqual(Connection.title("utun4", nil), "VPN")
        let live = Connection.current()
        print("LIVE connection: \(live?.title ?? "none"), address known: \(live?.address != nil)")
        XCTAssertNotNil(live)
    }
}
