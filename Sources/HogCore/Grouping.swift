import Foundation

public enum Grouping {
    /// The app a program file belongs to: the outermost bundle, so that browser helpers count as the browser.
    /// Tools and simulators inside Xcode are programs of their own, not Xcode.
    public static func appPath(of path: String) -> String? {
        var start = path.startIndex
        if let dev = path.range(of: ".app/Contents/Developer/") { start = dev.upperBound }
        guard let end = path.range(of: ".app/", range: start..<path.endIndex) else { return nil }
        return String(path[..<end.lowerBound]) + ".app"
    }

    public static let simulator = "Симулятор iOS"

    /// A running iPhone is hundreds of processes with the names of macOS services; together they are one thing.
    public static func isSimulated(_ path: String) -> Bool {
        path.contains(".simruntime/") || path.contains("/CoreSimulator/Devices/") || path.hasSuffix("/launchd_sim")
    }

    public static func appName(_ appPath: String) -> String {
        appPath.hasSuffix("/Applications/Simulator.app") ? simulator : String((appPath as NSString).lastPathComponent.dropLast(4))
    }

    private static let interpreters: Set<String> = ["node", "bun", "deno", "ruby", "java", "perl", "php", "bash", "sh", "zsh"]

    /// "node" says nothing when there are ten of them, so the script's name is added.
    public static func displayName(program: String, args: [String]) -> String {
        let low = program.lowercased()
        guard interpreters.contains(low) || low.hasPrefix("python"), args.count > 1 else { return program }
        var rest = args.dropFirst()
        while let a = rest.first {
            if a == "-m" || a == "-jar" {
                rest = rest.dropFirst()
                break
            }
            if a == "-c" || a == "-e" || !a.hasPrefix("-") { break }
            rest = rest.dropFirst()
        }
        guard let script = rest.first, !script.hasPrefix("-") else { return program }
        let short = (script as NSString).lastPathComponent
        return short.isEmpty ? program : "\(program): \(short.prefix(60))"
    }

    public static func rows(_ procs: [ProcInfo], grouped: Bool) -> [Row] {
        guard grouped else { return procs.map { Row(id: $0.id, name: $0.name, main: $0, procs: [$0], isGroup: false) } }
        var rows: [Row] = []
        var apps: [String: [ProcInfo]] = [:]
        for p in procs {
            if let app = p.appPath { apps["\(app)#\(p.uid)", default: []].append(p) }
            else { rows.append(Row(id: p.id, name: p.name, main: p, procs: [p], isGroup: false)) }
        }
        for (key, members) in apps {
            let app = members[0].appPath!
            let own = members.filter { $0.path.hasPrefix(app + "/Contents/MacOS/") }
            let main = (own.isEmpty ? members : own).min { ($0.startUs, $0.pid) < ($1.startUs, $1.pid) }!
            rows.append(Row(id: key, name: appName(app), main: main, procs: members, isGroup: true))
        }
        return rows
    }

    public static func sort(_ rows: [Row], by metric: Metric, descending: Bool) -> [Row] {
        rows.sorted { a, b in
            switch metric {
            case .name, .user:
                let x = metric == .name ? a.name : a.main.user, y = metric == .name ? b.name : b.main.user
                let order = x.localizedCaseInsensitiveCompare(y)
                if order != .orderedSame { return (order == .orderedAscending) != descending }
            default:
                let x = a.value(metric), y = b.value(metric)
                if x != y { return (x < y) != descending }
            }
            // Equal values keep a fixed order, otherwise idle rows would jump on every update.
            if a.memory != b.memory, metric != .memory { return a.memory > b.memory }
            return a.id < b.id
        }
    }
}
