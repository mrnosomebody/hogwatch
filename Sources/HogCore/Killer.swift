import CSys
import Foundation

public enum Signal: Int32, Sendable {
    case terminate = 15, kill = 9, pause = 17, resume = 19
}

public enum KillError: Error, Equatable {
    case forbidden(String)
    case gone
    case needsAdmin
    case cancelled
    case failed(String)
}

public enum Killer {
    /// Stopping these ends the login session or the whole Mac.
    static let sessionCritical: Set<String> = ["WindowServer", "loginwindow", "launchd", "kernel_task", "opendirectoryd", "logd", "securityd", "runningboardd"]

    /// Why it must not be touched at all.
    public static func forbidden(_ p: ProcInfo) -> String? {
        if p.pid <= 1 { return "\(p.name) — это ядро системы, его нельзя завершить" }
        if p.pid == getpid() { return "Это сам Hogwatch, его закрывает ⌘Q" }
        return nil
    }

    /// What the user should know before it is stopped.
    public static func warning(_ p: ProcInfo) -> String? {
        if sessionCritical.contains(p.name) { return "macOS завершит ваш сеанс: все программы закроются, несохранённое пропадёт." }
        if p.uid != getuid() { return "Это процесс другого пользователя (\(p.user)). Понадобится пароль администратора, а система может запустить его снова." }
        return nil
    }

    public static func isAlive(_ p: ProcInfo) -> Bool {
        var now = cs_proc()
        return cs_one(p.pid, &now) && now.start_us == p.startUs && now.status != 5
    }

    /// Checks that the pid still means the same process: the system reuses numbers.
    public static func send(_ signal: Signal, to p: ProcInfo) throws {
        if let why = forbidden(p) { throw KillError.forbidden(why) }
        guard isAlive(p) else { throw KillError.gone }
        if Darwin.kill(p.pid, signal.rawValue) == 0 { return }
        switch errno {
        case ESRCH: throw KillError.gone
        case EPERM: throw KillError.needsAdmin
        default: throw KillError.failed(String(cString: strerror(errno)))
        }
    }

    // MARK: Softer than killing

    /// Pausing a part of the system could freeze the whole screen, so only the user's own programs qualify.
    public static func canFreeze(_ p: ProcInfo) -> Bool {
        guard forbidden(p) == nil, p.uid == getuid(), !p.path.isEmpty else { return false }
        // Apple's own programs and web pages live in system folders, but are programs like any other.
        if p.path.hasPrefix("/System/"), p.path.contains("/Applications/") || p.path.contains("/WebKit.framework/") { return true }
        return !["/System/", "/usr/libexec/", "/usr/sbin/", "/Library/Apple/"].contains { p.path.hasPrefix($0) }
    }

    /// Background class: the process runs on the economical cores with slow disk and network.
    public static func tame(_ p: ProcInfo, _ on: Bool) throws {
        if let why = forbidden(p) { throw KillError.forbidden(why) }
        guard isAlive(p) else { throw KillError.gone }
        if setpriority(PRIO_DARWIN_PROCESS, id_t(p.pid), on ? PRIO_DARWIN_BG : 0) == 0 { return }
        throw errno == EPERM || errno == EACCES ? KillError.needsAdmin : KillError.failed(String(cString: strerror(errno)))
    }

    public static func isTamed(_ pid: Int32) -> Bool { cs_background(pid) }

    /// Shell line run as root. Built only from numbers and a date, never from a process name.
    static func adminCommand(_ signal: Signal, _ targets: [(pid: Int32, started: String)]) -> String {
        targets.map { "[ \"$(LC_ALL=C /bin/ps -o lstart= -p \($0.pid) | /usr/bin/xargs)\" = '\($0.started)' ] && /bin/kill -\(signal.rawValue) \($0.pid)" }
            .joined(separator: "; ") + "; true"
    }

    static func started(_ pid: Int32) -> String? {
        let words = Shell.run("/bin/ps", ["-o", "lstart=", "-p", "\(pid)"]).out.split(whereSeparator: \.isWhitespace)
        let text = words.joined(separator: " ")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " :"))
        return !text.isEmpty && text.unicodeScalars.allSatisfy(allowed.contains) ? text : nil
    }

    /// macOS itself asks for the password; the app never sees it. Blocks until the user answers.
    public static func sendAsAdmin(_ signal: Signal, to procs: [ProcInfo]) throws {
        let targets = procs.filter { forbidden($0) == nil && isAlive($0) }.compactMap { p in started(p.pid).map { (p.pid, $0) } }
        guard !targets.isEmpty else { throw KillError.gone }
        let command = adminCommand(signal, targets).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let r = Shell.run("/usr/bin/osascript", ["-e", "do shell script \"\(command)\" with administrator privileges"], timeout: 180)
        if r.status == 0 { return }
        if r.err.contains("-128") { throw KillError.cancelled }
        throw KillError.failed(r.err.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
