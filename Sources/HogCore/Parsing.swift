import Foundation

/// Output of the system's own command line tools, turned into values.
public enum Parsing {
    /// `ps` time: `MM:SS.cc`, `HH:MM:SS` or `D-HH:MM:SS`, in nanoseconds.
    public static func cpuTime(_ text: Substring) -> UInt64? {
        var rest = text
        var days = 0.0
        if let dash = rest.firstIndex(of: "-") {
            guard let d = Double(rest[..<dash]) else { return nil }
            days = d
            rest = rest[rest.index(after: dash)...]
        }
        var seconds = 0.0
        for part in rest.split(separator: ":") {
            guard let v = Double(part) else { return nil }
            seconds = seconds * 60 + v
        }
        return UInt64((days * 86400 + seconds) * 1e9)
    }

    /// `ps -axo pid=,rss=,time=`
    public static func ps(_ text: String) -> [Int32: (rss: UInt64, cpuNs: UInt64)] {
        var result: [Int32: (rss: UInt64, cpuNs: UInt64)] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int32(f[0]), let rss = UInt64(f[1]), let time = cpuTime(f[2]) else { continue }
            result[pid] = (rss * 1024, time)
        }
        return result
    }

    /// `nettop -P -L 1 -x -J bytes_in,bytes_out`: lines `name.pid,in,out,`. A name may hold dots and commas.
    public static func nettop(_ text: String) -> [Int32: (rx: UInt64, tx: UInt64)] {
        var result: [Int32: (rx: UInt64, tx: UInt64)] = [:]
        for line in text.split(separator: "\n") {
            var f = line.split(separator: ",", omittingEmptySubsequences: false)
            if f.last?.isEmpty == true { f.removeLast() }
            guard f.count >= 3, let tx = UInt64(f[f.count - 1]), let rx = UInt64(f[f.count - 2]) else { continue }
            let name = f[0..<(f.count - 2)].joined(separator: ",")
            guard let dot = name.lastIndex(of: "."), let pid = Int32(name[name.index(after: dot)...]) else { continue }
            let old = result[pid] ?? (0, 0)
            result[pid] = (old.rx + rx, old.tx + tx)
        }
        return result
    }

    /// `lsof -nP -iTCP -sTCP:LISTEN -FpcLn`: a letter and a value per line.
    public static func lsof(_ text: String) -> [PortInfo] {
        var pid: Int32 = 0
        var command = "", user = ""
        var seen = Set<String>()
        var result: [PortInfo] = []
        for line in text.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": command = value
            case "L": user = value
            case "n":
                guard let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
                let info = PortInfo(pid: pid, command: command, user: user, address: String(value[..<colon]), port: port)
                if seen.insert(info.id).inserted { result.append(info) }
            default: continue
            }
        }
        return result.sorted { ($0.port, $0.pid, $0.address) < ($1.port, $1.pid, $1.address) }
    }

    /// `launchctl list`: number, last status and label of everything macOS itself starts and looks after.
    public static func launchctl(_ text: String) -> Set<Int32> {
        Set(text.split(separator: "\n").compactMap { $0.split(separator: "\t").first.flatMap { Int32($0) } })
    }
}

public enum Shell {
    /// Runs a system tool and returns its output; it is stopped after `timeout`.
    public static func run(_ tool: String, _ args: [String], timeout: TimeInterval = 10, extra: [String: String] = [:]) -> (status: Int32, out: String, err: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        // Fixed language: otherwise numbers and dates follow the user's region.
        p.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory()].merging(extra) { $1 }
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, "", error.localizedDescription) }
        let watchdog = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        watchdog.cancel()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self), String(decoding: errData, as: UTF8.self))
    }
}
