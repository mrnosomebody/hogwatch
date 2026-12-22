import Darwin
import Foundation

public struct Container: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let image: String
    /// Compose project, empty for a container started by hand.
    public let project: String
    public let paused: Bool
    /// Percent of one core, like everywhere else.
    public var cpu = 0.0
    public var memory: UInt64 = 0
}

/// Looks inside OrbStack and Docker: for macOS all containers are one process.
/// Speaks to the engine's own socket, so the `docker` tool is not started and may even be missing.
public final class Docker: @unchecked Sendable {
    public enum Action: String, Sendable { case stop, restart }

    private let socket: String?
    private var last: [String: (cpu: UInt64, at: UInt64)] = [:]

    /// Where the running engine listens. OrbStack goes first: its socket is its own, `/var/run` may be stale.
    public static func findSocket(home: String = NSHomeDirectory()) -> String? {
        [home + "/.orbstack/run/docker.sock", home + "/.docker/run/docker.sock", home + "/.colima/default/docker.sock", "/var/run/docker.sock"]
            .first { (try? UnixHTTP.request("GET", "/_ping", socket: $0, timeout: 2))?.status == 200 }
    }

    /// The app whose virtual machine the containers live in.
    public static func isEngine(_ p: ProcInfo) -> Bool {
        guard let app = p.appPath else { return p.name == "limactl" || p.name == "colima" }
        return app.hasSuffix("/OrbStack.app") || app.hasSuffix("/Docker.app")
    }

    public init(socket: String?) { self.socket = socket }

    /// Running containers, the hungriest first. nil when the engine doesn't answer.
    /// Processor share needs two calls. Used from one queue.
    public func sample() -> [Container]? {
        guard let socket, let r = try? UnixHTTP.request("GET", "/containers/json", socket: socket, timeout: 3), r.status == 200 else { return nil }
        var now: [String: (cpu: UInt64, at: UInt64)] = [:]
        let list = Self.parseList(r.body).prefix(60).map { c -> Container in
            var c = c
            guard let s = try? UnixHTTP.request("GET", "/containers/\(c.id)/stats?stream=false&one-shot=true", socket: socket, timeout: 3),
                  s.status == 200, let stats = Self.parseStats(s.body) else { return c }
            let at = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
            c.memory = stats.memory
            if let old = last[c.id], at > old.at { c.cpu = delta(stats.cpu, old.cpu) / Double(at - old.at) * 100 }
            now[c.id] = (stats.cpu, at)
            return c
        }
        last = now
        return list.sorted { ($0.cpu, Double($0.memory), $0.name) > ($1.cpu, Double($1.memory), $1.name) }
    }

    /// Waits until the engine is done: a container gets ten seconds to finish by itself.
    public func perform(_ action: Action, on c: Container) throws {
        guard let socket else { throw KillError.gone }
        let r = try UnixHTTP.request("POST", "/containers/\(c.id)/\(action.rawValue)", socket: socket, timeout: 60)
        switch r.status {
        case 200..<300, 304: return
        case 404: throw KillError.gone
        default:
            let text = (try? JSONSerialization.jsonObject(with: r.body) as? [String: Any])?["message"] as? String
            throw KillError.failed(text ?? "код \(r.status)")
        }
    }

    /// Space that images without containers and the build cache take. The version of the interface is fixed: later ones answer differently.
    func diskUse() -> (images: Int64, cache: Int64)? {
        guard let socket, let r = try? UnixHTTP.request("GET", "/v1.44/system/df", socket: socket, timeout: 60), r.status == 200 else { return nil }
        return Self.parseDiskUse(r.body)
    }

    static func parseDiskUse(_ data: Data) -> (images: Int64, cache: Int64)? {
        guard let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func number(_ d: [String: Any], _ key: String) -> Int64 { (d[key] as? NSNumber)?.int64Value ?? 0 }
        let images = (s["Images"] as? [[String: Any]] ?? []).filter { number($0, "Containers") == 0 }.reduce(Int64(0)) { $0 + max(0, number($1, "Size") - max(0, number($1, "SharedSize"))) }
        let cache = (s["BuildCache"] as? [[String: Any]] ?? []).filter { $0["InUse"] as? Bool != true && $0["Shared"] as? Bool != true }.reduce(Int64(0)) { $0 + number($1, "Size") }
        return (images, cache)
    }

    /// Volumes and containers are never touched.
    func prune(images: Bool) -> Bool {
        let path = images ? "/v1.44/images/prune?filters=%7B%22dangling%22%3A%5B%22false%22%5D%7D" : "/v1.44/build/prune?all=true"
        guard let socket, let r = try? UnixHTTP.request("POST", path, socket: socket, timeout: 600) else { return false }
        return r.status == 200
    }

    static func parseList(_ data: Data) -> [Container] {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { c in
            // The id becomes a part of an address, so only what an id may consist of is taken.
            guard let id = c["Id"] as? String, !id.isEmpty, id.allSatisfy(\.isHexDigit) else { return nil }
            let name = (c["Names"] as? [String])?.first.map { $0.hasPrefix("/") ? String($0.dropFirst()) : $0 }
            let labels = c["Labels"] as? [String: String]
            return Container(id: id, name: name ?? String(id.prefix(12)), image: c["Image"] as? String ?? "",
                             project: labels?["com.docker.compose.project"] ?? "", paused: c["State"] as? String == "paused")
        }
    }

    static func parseStats(_ data: Data) -> (cpu: UInt64, memory: UInt64)? {
        guard let s = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let usage = (s["cpu_stats"] as? [String: Any])?["cpu_usage"] as? [String: Any],
              let cpu = (usage["total_usage"] as? NSNumber)?.uint64Value else { return nil }
        let m = s["memory_stats"] as? [String: Any]
        let used = (m?["usage"] as? NSNumber)?.uint64Value ?? 0
        // File cache is not what the container needs; `docker stats` leaves it out too.
        let detail = m?["stats"] as? [String: Any]
        let cache = ((detail?["inactive_file"] ?? detail?["total_inactive_file"]) as? NSNumber)?.uint64Value ?? 0
        return (cpu, used > cache ? used - cache : used)
    }
}

/// One small HTTP request over a unix socket. Version 1.0: the answer ends when the other side closes.
enum UnixHTTP {
    struct Response {
        let status: Int
        let body: Data
    }

    static func request(_ method: String, _ path: String, socket name: String, timeout: Int) throws -> Response {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw failure() }
        defer { close(fd) }
        var limit = timeval(tv_sec: timeout, tv_usec: 0), on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        // Otherwise an engine that quits meanwhile would end this app with SIGPIPE.
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(name.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw KillError.failed("слишком длинный путь") }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw failure() }

        let text = Array("\(method) \(path) HTTP/1.0\r\nHost: docker\r\nContent-Length: 0\r\n\r\n".utf8)
        guard send(fd, text, text.count, 0) == text.count else { throw failure() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16384)
        while data.count < 8 << 20 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                throw failure()
            }
            data.append(contentsOf: buffer[0..<n])
        }
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { throw KillError.failed("непонятный ответ") }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        let words = head.components(separatedBy: "\r\n")[0].split(separator: " ")
        guard words.count >= 2, let status = Int(words[1]) else { throw KillError.failed("непонятный ответ") }
        return Response(status: status, body: Data(data[end.upperBound...]))
    }

    private static func failure() -> KillError { .failed(String(cString: strerror(errno))) }
}
