import Darwin
import Foundation
import SystemConfiguration

/// Speeds of the last day: an hour in detail, the rest by minutes. About 80 KB when full, nothing is written to disk.
public final class NetLog {
    public struct Point: Equatable, Sendable {
        public var at: Date
        public var down, up: Double
    }

    public enum Span: Int, CaseIterable, Sendable { case minute = 60, five = 300, quarter = 900, hour = 3600, day = 86400 }

    private var fine: [Point] = []
    private var minutes: [Point] = []
    /// Bytes since the log began.
    public private(set) var received = 0.0
    public private(set) var sent = 0.0
    public private(set) var since: Date?

    public init() {}

    /// Speeds in bytes per second, kept up for `seconds`.
    public func add(down: Double, up: Double, seconds: Double, at now: Date = Date()) {
        if since == nil { since = now }
        received += down * seconds
        sent += up * seconds
        // Old points go in portions, moving the whole list each time would cost more.
        if fine.count >= 1500 { fine.removeFirst(300) }
        fine.append(Point(at: now, down: down, up: up))
        if let last = minutes.last, now.timeIntervalSince(last.at) < 60, now >= last.at {
            minutes[minutes.count - 1].down = max(last.down, down)
            minutes[minutes.count - 1].up = max(last.up, up)
        } else {
            if minutes.count >= 1700 { minutes.removeFirst(200) }
            minutes.append(Point(at: now, down: down, up: up))
        }
    }

    /// At most `limit` points of the span, each the largest of those it stands for, so peaks stay visible.
    public func points(_ span: Span, now: Date = Date(), limit: Int = 120) -> [Point] {
        let from = now.addingTimeInterval(-Double(span.rawValue))
        let all = (span == .day ? minutes : fine).filter { $0.at >= from && $0.at <= now }
        guard all.count > limit else { return all }
        let slot = Double(span.rawValue) / Double(limit)
        var result: [Point] = [], current = -1
        for p in all {
            let n = Int(p.at.timeIntervalSince(from) / slot)
            if n == current {
                result[result.count - 1].down = max(result[result.count - 1].down, p.down)
                result[result.count - 1].up = max(result[result.count - 1].up, p.up)
            } else {
                current = n
                result.append(p)
            }
        }
        return result
    }
}

/// How this Mac is connected now. The name of the Wi-Fi network is not asked for: macOS gives it only together with the location.
public struct Connection: Equatable, Sendable {
    public let interface: String
    public let title: String
    public let address: String?

    /// nil: there is no network.
    public static func current() -> Connection? {
        guard let store = SCDynamicStoreCreate(nil, "Hogwatch" as CFString, nil, nil) else { return nil }
        func value(_ key: String) -> [String: Any]? { SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any] }
        guard let name = (value("State:/Network/Global/IPv4") ?? value("State:/Network/Global/IPv6"))?["PrimaryInterface"] as? String else { return nil }
        let address = (value("State:/Network/Interface/\(name)/IPv4")?["Addresses"] as? [String])?.first
            ?? (value("State:/Network/Interface/\(name)/IPv6")?["Addresses"] as? [String])?.first
        let kind = (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface])?.first { SCNetworkInterfaceGetBSDName($0) as String? == name }
            .flatMap { SCNetworkInterfaceGetInterfaceType($0) as String? }
        return Connection(interface: name, title: title(name, kind), address: address)
    }

    static func title(_ interface: String, _ kind: String?) -> String {
        if kind == kSCNetworkInterfaceTypeIEEE80211 as String { return "Wi-Fi" }
        if ["utun", "ppp", "ipsec"].contains(where: interface.hasPrefix) { return "VPN" }
        return kind == kSCNetworkInterfaceTypeEthernet as String ? "Кабель" : "Сеть"
    }
}
