import Foundation

/// Silent until a process misbehaves for long: holds a whole core or its memory only grows.
public final class Watchdog {
    public enum Trouble: Equatable, Sendable {
        case busy(minutes: Int)
        case leaking(grownBy: UInt64, hours: Double)
    }

    public struct Alert: Sendable {
        public let proc: ProcInfo
        public let trouble: Trouble
    }

    /// A core that is busy for this long is worth a word.
    public var busyMinutes = 10
    public var muted: Set<String> = []

    static let busyCpu = 90.0
    static let memoryStep: TimeInterval = 600
    static let memoryPoints = 7  // an hour
    static let leastGrowth: UInt64 = 1 << 30

    private var hotSince: [String: Date] = [:]
    private var memory: [String: [UInt64]] = [:]
    private var memoryAt = Date.distantPast
    private var told: Set<String> = []

    public init() {}

    public func check(_ procs: [ProcInfo], at now: Date = Date()) -> [Alert] {
        var alerts: [Alert] = []
        var hot: [String: Date] = [:]
        for p in procs where p.cpu >= Self.busyCpu && p.pid > 1 {
            let since = hotSince[p.id] ?? now
            hot[p.id] = since
            let minutes = now.timeIntervalSince(since) / 60
            if minutes >= Double(busyMinutes), !muted.contains(p.name), told.insert(p.id + "c").inserted {
                alerts.append(Alert(proc: p, trouble: .busy(minutes: Int(minutes))))
            }
        }
        hotSince = hot

        if now.timeIntervalSince(memoryAt) >= Self.memoryStep {
            memoryAt = now
            var next: [String: [UInt64]] = [:]
            // Small processes can't leak a gigabyte unnoticed: they get here once they are big.
            for p in procs where !p.limited && p.memory > 200 << 20 {
                let log = Array(((memory[p.id] ?? []) + [p.memory]).suffix(Self.memoryPoints))
                next[p.id] = log
                guard log.count == Self.memoryPoints, let first = log.first, let last = log.last, last > first else { continue }
                let onlyUp = zip(log, log.dropFirst()).allSatisfy { Double($1) >= Double($0) * 0.98 }
                if onlyUp, last - first >= Self.leastGrowth, Double(last) >= Double(first) * 1.5, !muted.contains(p.name), told.insert(p.id + "m").inserted {
                    alerts.append(Alert(proc: p, trouble: .leaking(grownBy: last - first, hours: Double(Self.memoryPoints - 1) * Self.memoryStep / 3600)))
                }
            }
            memory = next
            let alive = Set(procs.map(\.id))
            told = told.filter { alive.contains(String($0.dropLast())) }
        }
        return alerts
    }
}
