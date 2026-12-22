import Foundation

/// One thing worth attention, said in words, with what it is about.
public struct Finding: Identifiable, Sendable {
    public enum Kind: Sendable, Equatable { case memory, heat, hog, disk, leftovers, awake }

    public let id: String
    public let kind: Kind
    public let title: String
    public let detail: String
    /// Programs the buttons act on; empty when nothing should be touched.
    public var rows: [Row] = []
    public var leftovers: [Leftover] = []
}

/// Turns numbers into an answer: what is wrong now and who is to blame.
public enum Advisor {
    public static let awakeAge = 2 * 3600.0

    /// Parts of macOS that are often seen working hard. Closing them helps nobody.
    static let known: [String: String] = [
        "kernel_task": "Так macOS остужает процессор: занимает его, чтобы другие не грели. Поможет прохлада и меньше нагрузки.",
        "WindowServer": "Он рисует экран. Обычно виноваты анимации, много окон или большой монитор.",
        "mds": spotlight, "mds_stores": spotlight, "mdworker": spotlight, "mdworker_shared": spotlight, "mdbulkimport": spotlight,
        "backupd": "Time Machine делает копию. Закончит и успокоится.",
        "photoanalysisd": "«Фото» разбирает снимки. Пройдёт само, быстрее на зарядке.",
        "mediaanalysisd": "macOS разбирает фото и видео. Пройдёт само, быстрее на зарядке.",
        "softwareupdated": "Готовится обновление macOS. Пройдёт само.",
        "XprotectService": "macOS проверяет программы на вирусы. Пройдёт само.",
        "syspolicyd": "macOS проверяет программы перед запуском. Часто бывает во время сборки кода.",
        "bird": icloud, "cloudd": icloud, "fileproviderd": icloud,
        "coreaudiod": "Он отвечает за звук. Если долго не проходит, поможет перезагрузка.",
    ]
    private static let spotlight = "Это поиск Spotlight записывает новые файлы. Закончит и успокоится."
    private static let icloud = "Это iCloud передаёт файлы. Закончит и успокоится."

    /// `groups` are the rows by program, `insideEngine` names the greediest container.
    public static func findings(groups: [Row], system s: SystemInfo, streaks: [BlackBox.Streak], scan: Scan, ignored: Set<String> = [],
                                insideEngine: String? = nil, now: Date = Date(), awakeAge: TimeInterval = Advisor.awakeAge) -> [Finding] {
        var list: [Finding] = []

        if s.memory.pressure >= 2 {
            let big = Grouping.sort(groups.filter { $0.isGroup && !$0.main.stopped && Killer.canFreeze($0.main) && $0.memory > 300 << 20 }, by: .memory, descending: true).prefix(3)
            list.append(Finding(id: "memory", kind: .memory, title: s.memory.pressure >= 4 ? "Памяти почти не осталось" : "Памяти не хватает",
                                detail: (s.memory.swapUsed > 1 << 30 ? "Mac уже переложил \(Format.bytes(Double(s.memory.swapUsed))) на диск и из-за этого замедляется." : "Mac сжимает память и может замедляться.")
                                    + (big.isEmpty ? "" : " Больше всего освободится, если закрыть:"), rows: Array(big)))
        }

        if s.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            list.append(Finding(id: "heat", kind: .heat, title: "Mac перегрелся и сам себя замедляет",
                                detail: (s.cpuTemp.map { "Процессор \(Format.celsius($0)). " } ?? "") + "Помогут меньше нагрузки, твёрдая поверхность и прохлада."))
        }

        for h in streaks where (h.cpu >= 150 && h.minutes >= 2) || (h.cpu >= 80 && h.minutes >= 10) {
            let id = "hog:\(h.name)"
            guard !ignored.contains(id), let row = groups.filter({ $0.name == h.name }).max(by: { $0.cpu < $1.cpu }) else { continue }
            let mine = Killer.canFreeze(row.main)
            var why = "В среднем \(cores(h.cpu)) из \(max(1, s.cores.count))."
            if Docker.isEngine(row.main), let insideEngine { why += " Внутри больше всех берёт контейнер \(insideEngine)." }
            else if let text = known[h.name] { why += " " + text }
            else if !mine { why += " Это часть macOS (\(Explain.about(row))), закрывать не стоит." }
            else if row.main.stopped { why += " Сейчас на паузе." }
            else if row.main.tamed { why += " Уже на экономных ядрах, другим почти не мешает." }
            list.append(Finding(id: id, kind: .hog, title: "\(h.name) грузит процессор уже \(Format.duration(h.minutes * 60))", detail: why, rows: mine ? [row] : []))
        }

        if let v = s.volumes.first(where: { $0.path == "/" }), v.available < 15_000_000_000 || Double(v.available) < Double(v.total) * 0.05 {
            list.append(Finding(id: "disk", kind: .disk, title: "На диске осталось \(Format.bytes(Double(v.available), base: 1000))",
                                detail: "Когда места почти нет, macOS работает медленнее, а обновления и сборки падают."))
        }

        let left = scan.leftovers.filter { !ignored.contains($0.key) && Killer.isAlive($0.procs[0]) }
        if !left.isEmpty {
            let memory = left.reduce(0) { $0 + $1.memory }
            list.append(Finding(id: "leftovers", kind: .leftovers, title: "Похоже, забыто после работы: \(left.count)",
                                detail: "Давно запущено и сейчас ничего не делает. Вместе держит \(Format.bytes(Double(memory))) памяти.", leftovers: left))
        }

        for a in scan.awake where now.timeIntervalSince(a.since) >= awakeAge {
            guard let row = groups.first(where: { $0.procs.contains { $0.pid == a.pid } }), let p = row.procs.first(where: { $0.pid == a.pid }), Killer.canFreeze(row.main) || p.name == "caffeinate" else { continue }
            let id = "awake:\(row.name)"
            guard !ignored.contains(id), !list.contains(where: { $0.id == id }) else { continue }
            let parent = p.name == "caffeinate" ? groups.first { $0.procs.contains { $0.pid == p.ppid && p.ppid > 1 } }?.name : nil
            list.append(Finding(id: id, kind: .awake, title: "\(row.name) не даёт Mac уснуть уже \(Format.duration(now.timeIntervalSince(a.since)))",
                                detail: (parent.map { "Запустила программа «\($0)». " } ?? "") + "Без присмотра Mac не заснёт сам и будет тратить батарею.", rows: [row]))
        }
        return list
    }

    private static func cores(_ cpu: Double) -> String { String(Format.percent(cpu / 100).dropLast()) + " ядра" }
}
