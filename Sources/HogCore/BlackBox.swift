import Foundation

/// The last day of the machine: every ten seconds the load and who caused it.
/// A record is 22 small numbers, so a day takes about 400 KB in memory and on disk.
public final class BlackBox: @unchecked Sendable {
    public struct Culprit: Sendable, Equatable {
        public let name: String
        /// Percent of one core, or bytes.
        public let value: Double
    }

    public struct Moment: Sendable {
        public let time: Date
        public let cpu: Double
        public let memory: Double
        public let celsius: Double?
        public let byCpu: [Culprit]
        public let byMemory: [Culprit]
    }

    public struct Point: Sendable {
        public let time: Date
        public let cpu: Double
        public let memory: Double
    }

    static let width = 22
    static let cpuSlots = 5, memorySlots = 3
    public static let step: TimeInterval = 10
    static let capacity = 8640
    private static let none = UInt16.max

    private let lock = NSLock()
    private var data: [UInt16] = []
    private var names: [String] = []
    private var index: [String: UInt16] = [:]
    private var savedRecords = 0
    private var savedNames = 0
    private let folder: URL?

    /// Without a folder nothing is written to disk.
    public init(folder: URL?, now: Date = Date()) {
        self.folder = folder
        data.reserveCapacity(Self.capacity * Self.width)
        load(now)
    }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Hogwatch")
    }

    public var isEmpty: Bool { lock.withLock { data.isEmpty } }

    public func add(_ rows: [Row], system s: SystemInfo, at now: Date = Date()) {
        func top(_ metric: Metric, _ n: Int) -> [Row] {
            // A short list is enough: sorting everything every time would be waste.
            var best: [Row] = []
            for r in rows where r.value(metric) > 0 {
                if best.count == n, r.value(metric) <= best[n - 1].value(metric) { continue }
                best.insert(r, at: best.firstIndex { $0.value(metric) < r.value(metric) } ?? best.count)
                if best.count > n { best.removeLast() }
            }
            return best
        }
        let cpu = top(.cpu, Self.cpuSlots), memory = top(.memory, Self.memorySlots)
        lock.withLock {
            let t = UInt32(max(0, now.timeIntervalSince1970))
            var r: [UInt16] = [UInt16(t & 0xffff), UInt16(t >> 16), UInt16(clamping: Int(s.cpu * 10)), UInt16(clamping: Int(s.memory.usedShare * 1000)),
                               UInt16(clamping: Int(s.cpuTemp ?? 0)), 0]
            for i in 0..<Self.cpuSlots { r += i < cpu.count ? [number(cpu[i].name), UInt16(clamping: Int(cpu[i].cpu * 10))] : [Self.none, 0] }
            for i in 0..<Self.memorySlots { r += i < memory.count ? [number(memory[i].name), UInt16(clamping: Int(memory[i].memory >> 20))] : [Self.none, 0] }
            data += r
            if data.count > Self.capacity * Self.width {
                // Cut an hour at once, not one record each time.
                let cut = 360 * Self.width
                data.removeFirst(cut)
                savedRecords = max(0, savedRecords - 360)
            }
        }
    }

    private func number(_ name: String) -> UInt16 {
        if let n = index[name] { return n }
        guard names.count < Int(Self.none) - 1 else { return Self.none }
        let clean = name.replacingOccurrences(of: "\n", with: " ")
        names.append(clean)
        index[name] = UInt16(names.count - 1)
        return UInt16(names.count - 1)
    }

    private func time(_ i: Int) -> UInt32 { UInt32(data[i * Self.width]) | UInt32(data[i * Self.width + 1]) << 16 }

    /// The highest load in each of `count` equal parts of the period; nil where the Mac was off or asleep.
    public func series(from: Date, to: Date, count: Int) -> [Point?] {
        var result = [Point?](repeating: nil, count: count)
        let span = to.timeIntervalSince(from)
        guard span > 0, count > 0 else { return result }
        lock.withLock {
            for i in 0..<(data.count / Self.width) {
                let t = Date(timeIntervalSince1970: Double(time(i)))
                let b = Int(t.timeIntervalSince(from) / span * Double(count))
                guard t >= from, b >= 0, b < count else { continue }
                let cpu = Double(data[i * Self.width + 2]) / 10, memory = Double(data[i * Self.width + 3]) / 10
                if let old = result[b], old.cpu >= cpu { continue }
                result[b] = Point(time: t, cpu: cpu, memory: memory)
            }
        }
        return result
    }

    /// The record closest to the time, if there is one within a minute.
    public func moment(at date: Date) -> Moment? {
        lock.withLock {
            let count = data.count / Self.width
            guard count > 0 else { return nil }
            let wanted = date.timeIntervalSince1970
            var best = 0
            for i in 0..<count where abs(Double(time(i)) - wanted) < abs(Double(time(best)) - wanted) { best = i }
            guard abs(Double(time(best)) - wanted) <= 60 else { return nil }
            let r = Array(data[(best * Self.width)..<((best + 1) * Self.width)])
            func list(_ start: Int, _ n: Int, _ scale: Double) -> [Culprit] {
                (0..<n).compactMap { k in
                    let id = Int(r[start + k * 2])
                    return id < names.count ? Culprit(name: names[id], value: Double(r[start + k * 2 + 1]) * scale) : nil
                }
            }
            return Moment(time: Date(timeIntervalSince1970: Double(time(best))), cpu: Double(r[2]) / 10, memory: Double(r[3]) / 10,
                          celsius: r[4] > 0 ? Double(r[4]) : nil,
                          byCpu: list(6, Self.cpuSlots, 0.1), byMemory: list(6 + Self.cpuSlots * 2, Self.memorySlots, 1_048_576))
        }
    }

    // MARK: Disk

    private var recordFile: URL? { folder?.appendingPathComponent("history.bin") }
    private var nameFile: URL? { folder?.appendingPathComponent("names.txt") }

    /// Appends what is new. Called every few minutes and on quit.
    public func save() {
        guard let recordFile, let nameFile, let folder else { return }
        lock.withLock {
            let fresh = Array(data[min(data.count, savedRecords * Self.width)...])
            guard !fresh.isEmpty else { return }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let text = names[savedNames...].map { $0 + "\n" }.joined()
            // Names first: a record without its name would point at a wrong program.
            guard Self.append(Data(text.utf8), to: nameFile), Self.append(fresh.withUnsafeBytes { Data($0) }, to: recordFile) else { return }
            savedNames = names.count
            savedRecords = data.count / Self.width
        }
    }

    private static func append(_ bytes: Data, to url: URL) -> Bool {
        if !FileManager.default.fileExists(atPath: url.path) {
            return FileManager.default.createFile(atPath: url.path, contents: bytes, attributes: [.posixPermissions: 0o600])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? h.close() }
        return (try? h.seekToEnd()) != nil && (try? h.write(contentsOf: bytes)) != nil
    }

    /// Reads the last day and rewrites the files without what is older.
    private func load(_ now: Date) {
        guard let recordFile, let nameFile, let raw = try? Data(contentsOf: recordFile), let text = try? String(contentsOf: nameFile, encoding: .utf8) else { return }
        let oldNames = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let count = raw.count / 2 / Self.width
        var numbers = [UInt16](repeating: 0, count: count * Self.width)
        _ = numbers.withUnsafeMutableBytes { raw.copyBytes(to: $0, count: count * Self.width * 2) }
        let oldest = UInt32(max(0, now.timeIntervalSince1970 - Double(Self.capacity) * Self.step)), newest = UInt32(now.timeIntervalSince1970 + 60)
        for i in max(0, count - Self.capacity)..<count {
            var r = Array(numbers[(i * Self.width)..<((i + 1) * Self.width)])
            let t = UInt32(r[0]) | UInt32(r[1]) << 16
            guard t >= oldest, t <= newest else { continue }
            for k in stride(from: 6, to: Self.width, by: 2) where r[k] != Self.none {
                r[k] = Int(r[k]) < oldNames.count ? number(oldNames[Int(r[k])]) : Self.none
            }
            data += r
        }
        try? FileManager.default.removeItem(at: recordFile)
        try? FileManager.default.removeItem(at: nameFile)
        save()
    }
}
