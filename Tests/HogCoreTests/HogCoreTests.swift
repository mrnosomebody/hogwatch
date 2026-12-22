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
