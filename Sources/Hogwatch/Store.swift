import AppKit
import HogCore
import ServiceManagement
import SwiftUI
import UserNotifications

enum Tab: String, CaseIterable { case now, processes, history, system, disk, ports, free, settings }
enum Scope: String, CaseIterable { case all, mine, others }

struct History {
    var cpu: [Float] = []
    var memory: [Float] = []
    mutating func add(_ c: Double, _ m: UInt64) {
        cpu.append(Float(c))
        memory.append(Float(m))
        if cpu.count > 60 {
            cpu.removeFirst()
            memory.removeFirst()
        }
    }
}

/// A process we stopped ourselves; remembered on disk so that a crash can't leave it frozen for good.
struct Frozen: Codable, Equatable {
    let pid: Int32
    let start: UInt64
    let name: String
}

@MainActor
final class Store: ObservableObject {
    @Published private(set) var snapshot = Snapshot()
    @Published private(set) var rows: [Row] = []
    @Published private(set) var visible: [Row] = []
    @Published private(set) var ports: [PortInfo] = []
    @Published private(set) var ready = false
    @Published var selection: Set<String> = []
    @Published var search = "" { didSet { arrange() } }
    @Published var paused = false
    @Published var message: String?
    @Published private(set) var frozen: [Frozen] = [] { didSet { UserDefaults.standard.set(try? JSONEncoder().encode(frozen), forKey: "frozen") } }
    @Published private(set) var historyAt = Date()
    /// nil: no engine is running or it doesn't answer.
    @Published private(set) var containers: [Container]?
    @Published private(set) var busyContainers: Set<String> = []
    /// Energy by program since Hogwatch started, watt-hours.
    @Published private(set) var energy: [(name: String, wh: Double)] = []
    /// What is wrong now, the most important first. Looked for only while the window or the panel is open.
    @Published private(set) var findings: [Finding] = []
    @Published private(set) var totals: BlackBox.Totals?
    /// The first look around is done, so silence means that all is well.
    @Published private(set) var lookedAround = false
    @Published private(set) var cleaning = false
    /// Found on the disk; nil before the first look.
    @Published private(set) var junk: [JunkSection]?
    @Published private(set) var junkStep: String?
    @Published var junkChosen: Set<String> = []
    @Published private(set) var sort = Metric.cpu
    @Published private(set) var descending = true

    @AppStorage("tab") var tab = Tab.now { didSet { wake() } }
    @AppStorage("grouped") var grouped = true { didSet { regroup() } }
    @AppStorage("scope") var scope = Scope.all { didSet { arrange() } }
    @AppStorage("look") var lookID = LookID.system { didSet { applyAppearance() } }
    @AppStorage("interval") var interval = 2.0
    @AppStorage("menuMemory") var menuMemory = true
    @AppStorage("menuNetwork") var menuNetwork = true
    @AppStorage("menuBar") var menuBar = true { didSet { onMenuBarChange() } }
    @AppStorage("guard") var guardOn = true { didSet { askNotifications() } }
    @AppStorage("busyMinutes") var busyMinutes = 10
    @AppStorage("fnSwitch") var fnSwitch = false {
        didSet {
            if fnSwitch, !FnSwitcher.allowed { FnSwitcher.ask() }
            applyFn()
            stayForFn()
        }
    }
    @Published var muted = Set(UserDefaults.standard.stringArray(forKey: "muted") ?? []) { didSet { UserDefaults.standard.set(Array(muted), forKey: "muted") } }
    @Published var ignored = Set(UserDefaults.standard.stringArray(forKey: "ignored") ?? []) { didSet { UserDefaults.standard.set(Array(ignored), forKey: "ignored") } }
    @Published private(set) var freeList = Set(UserDefaults.standard.stringArray(forKey: "freeList") ?? []) { didSet { UserDefaults.standard.set(Array(freeList), forKey: "freeList") } }

    var openWindow: () -> Void = {}
    var onMenuBarChange: () -> Void = {}
    var keyWindow: () -> NSWindow? = { nil }
    var popoverOpen = false { didSet { wake() } }
    private(set) var isHot = false
    /// Filled by the menu bar, which is there all the time.
    let net = NetLog()
    /// The panel opens where the click was: on the boar or on the speeds.
    @Published var panelNet = false

    /// The greediest program of each resource, for the cards.
    private(set) var leaders: [Metric: Row] = [:]
    private var abouts: [String: String] = [:]
    /// Whole-machine series for the cards, one point per update.
    private(set) var series: [Metric: [Double]] = [:]
    private(set) var histories: [String: History] = [:]
    let blackBox = BlackBox(folder: UserDefaults.standard.bool(forKey: "noHistory") ? nil : BlackBox.defaultFolder)

    private let queue = DispatchQueue(label: "hogwatch.sampler", qos: .utility)
    private let sampler = Sampler()
    private let watchdog = Watchdog()
    private let fn = FnSwitcher()
    private let dockerQueue = DispatchQueue(label: "hogwatch.docker", qos: .utility)
    private var docker: Docker?
    private var dockerBusy = false
    private var dockerAt = Date.distantPast
    private var scan = Scan()
    private var scanBusy = false
    private var scanAt = Date.distantPast
    private var streaks: [BlackBox.Streak] = []
    private var advisedAt = Date.distantPast
    /// For pictures of the screens: "-noAge YES" takes everything for old.
    private let noAge = UserDefaults.standard.bool(forKey: "noAge")
    private var joules: [String: Double] = [:]
    private var lastTick: Date?
    private var recordedAt = Date.distantPast
    private var savedAt = Date()
    private var messageTask: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var loop: Task<Void, Never>?

    /// In the background one look at the processes every ten seconds is enough.
    private static let quietInterval = BlackBox.step

    func start() {
        if let start = UserDefaults.standard.string(forKey: "sort").flatMap(Metric.init(rawValue:)) { sort = start }
        applyAppearance()
        applyFn()
        stayForFn()
        askNotifications()
        frozen = (UserDefaults.standard.data(forKey: "frozen").flatMap { try? JSONDecoder().decode([Frozen].self, from: $0) } ?? [])
            .filter { Killer.isAlive(ProcInfo(pid: $0.pid, startUs: $0.start)) }
        loop = Task { [weak self] in
            var ticks = 0
            while let self {
                if !(self.paused && self.onScreen) || ticks == 0 { await self.update() }
                ticks += 1
                // The first rates need two pictures, so the second one is taken soon.
                let pause = ticks == 1 ? 0.8 : (self.onScreen ? self.interval : Self.quietInterval)
                let nap = Task { _ = try? await Task.sleep(for: .seconds(pause), tolerance: .seconds(pause * 0.1)) }
                self.nap = nap
                await nap.value
            }
        }
    }

    /// Takes the next picture now.
    func wake() { nap?.cancel() }

    /// Alerts and menus follow the look too.
    func applyAppearance() {
        NSApp?.appearance = Look.named(lookID).dark.map { NSAppearance(named: $0 ? .darkAqua : .aqua)! }
    }

    func applyFn() {
        if fnSwitch { fn.start() } else { fn.stop() }
    }

    /// The language key works only while Hogwatch runs, so it starts with the Mac. Done once: switched off by hand it stays off.
    private func stayForFn() {
        let d = UserDefaults.standard, path = Bundle.main.bundlePath
        guard fnSwitch, !d.bool(forKey: "stayedForFn"), path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/") else { return }
        do {
            if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            d.set(true, forKey: "stayedForFn")
        } catch { say("Не получилось включить запуск при входе: \(error.localizedDescription)") }
    }

    private var onScreen: Bool { popoverOpen || windowVisible }

    private var windowVisible: Bool {
        keyWindow()?.occlusionState.contains(.visible) ?? false
    }

    private func update() async {
        let sampler = sampler
        let full = onScreen
        let wantPorts = full && (tab == .ports || (!selection.isEmpty && ports.isEmpty))
        let (snap, newPorts) = await withCheckedContinuation { done in
            queue.async { autoreleasepool { done.resume(returning: (sampler.sample(full: full), wantPorts ? Ports.listening() : nil)) } }
        }
        isHot = (snap.system.cpuTemp ?? 0) >= 90 || snap.system.thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        let groups = Grouping.rows(snap.procs, grouped: true)
        keepRecord(snap, groups)
        // Without a screen nothing is published: nobody would see it.
        guard full else { return }
        let s = snap.system
        for (metric, value) in [
            (Metric.cpu, s.cpu), (.memory, s.memory.usedShare * 100), (.gpu, s.gpu ?? 0),
            (.disk, s.diskRead + s.diskWrite), (.network, s.netIn + s.netOut),
        ] { series[metric] = Array(((series[metric] ?? []) + [value]).suffix(60)) }
        for m in [Metric.cpu, .memory, .gpu, .disk, .network] { leaders[m] = groups.max { $0.value(m) < $1.value(m) }.flatMap { $0.value(m) > 0 ? $0 : nil } }
        snapshot = snap
        if let newPorts, newPorts != ports { ports = newPorts }
        regroup(record: true)
        lookIntoContainers()
        lookAround(groups)
        energy = joules.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, $0.value / 3600) }
        ready = true
        // For pictures of the screens: "-preselect 2" selects the second row at launch.
        if preselect > 0, series[.cpu]?.count == 3, visible.count >= preselect { selection = [visible[preselect - 1].id] }
    }

    /// The black box, the watchdog and the energy account work with and without the window.
    private func keepRecord(_ snap: Snapshot, _ groups: [Row]) {
        let now = snap.time
        if let last = lastTick {
            // A long gap is sleep, not work.
            let dt = min(30, now.timeIntervalSince(last))
            for g in groups where g.watts > 0.001 { joules[g.name, default: 0] += g.watts * dt }
        }
        lastTick = now
        // The very first picture has no rates yet.
        guard now.timeIntervalSince(recordedAt) >= Self.quietInterval - 1, snap.ownCpu > 0 else { return }
        recordedAt = now
        blackBox.add(groups, system: snap.system, at: now)
        if onScreen { historyAt = now }
        if now.timeIntervalSince(savedAt) > 300 {
            savedAt = now
            queue.async { [blackBox] in blackBox.save() }
        }
        guard guardOn else { return }
        watchdog.busyMinutes = busyMinutes
        watchdog.muted = muted
        for alert in watchdog.check(snap.procs, at: now) { notify(alert) }
    }

    // MARK: What is wrong now

    private func lookAround(_ groups: [Row]) {
        guard tab == .now || popoverOpen else { return }
        if advisedAt != recordedAt {
            advisedAt = recordedAt
            streaks = blackBox.streaks()
            totals = blackBox.totals(5)
        }
        findings = Advisor.findings(groups: groups, system: snapshot.system, streaks: streaks, scan: scan, ignored: ignored,
                                    insideEngine: culprit, awakeAge: noAge ? 0 : Advisor.awakeAge)
        guard !scanBusy, Date().timeIntervalSince(scanAt) >= 30 else { return }
        scanBusy = true
        scanAt = Date()
        let procs = snapshot.procs, ages = noAge ? Leftovers.Ages.none : .normal
        queue.async { [weak self] in
            let result = autoreleasepool { Scan.take(procs, ages: ages) }
            Task { @MainActor in
                guard let self else { return }
                self.scanBusy = false
                guard self.onScreen else { return }
                self.scan = result
                self.lookedAround = true
                self.wake()
            }
        }
    }

    func ignore(_ key: String) {
        ignored.insert(key)
        say("Больше не напомню. Вернуть можно в настройках.")
        wake()
    }

    func clean(_ list: [Leftover]) {
        guard !list.isEmpty, !cleaning else { return }
        let run = { [weak self] in
            guard let self else { return }
            self.cleaning = true
            Task {
                let left = await Task.detached { () async -> Bool in
                    let asked = Leftovers.stop(list)
                    for _ in 0..<20 where asked.contains(where: Killer.isAlive) { try? await Task.sleep(for: .milliseconds(250)) }
                    return asked.contains(where: Killer.isAlive)
                }.value
                self.cleaning = false
                self.say(left ? "Не всё закрылось. Остальное можно убить в разделе «Процессы»." : "Убрано, освободилось около \(Format.bytes(Double(list.reduce(0) { $0 + $1.memory })))")
                self.scanAt = .distantPast
                self.wake()
            }
        }
        guard list.count > 1 else { return run() }
        ask("Убрать всё из списка?", list.map(\.name).joined(separator: "\n"), button: "Убрать", run)
    }

    // MARK: Disk

    /// Runs only when asked: walking the folders takes a minute.
    func lookForJunk() {
        guard junkStep == nil else { return }
        junkStep = "Смотрю кэши инструментов"
        junk = junk ?? []
        let procs = snapshot.procs
        Task {
            var found: [JunkSection] = []
            @MainActor func add(_ s: JunkSection?, next: String?) {
                if let s, !s.items.isEmpty { found.append(s) }
                junk = found.sorted { $0.bytes > $1.bytes }
                junkStep = next
            }
            add(await Task.detached(priority: .utility) { Storage.caches(running: procs) }.value, next: "Смотрю симуляторы")
            add(await Task.detached(priority: .utility) { Storage.simulators() }.value, next: "Смотрю Docker")
            add(await Task.detached(priority: .utility) { () -> JunkSection? in
                procs.contains(where: Docker.isEngine) ? Storage.docker(Docker(socket: Docker.findSocket())) : nil
            }.value, next: "Ищу библиотеки в проектах")
            add(await Task.detached(priority: .utility) {
                Storage.projects(folders: Set(procs.filter { $0.uid == getuid() }.map { Sampler.folder($0.pid) }))
            }.value, next: nil)
            junkChosen.formIntersection(found.flatMap(\.items).map(\.id))
        }
    }

    var chosenJunk: [Junk] { (junk ?? []).flatMap(\.items).filter { junkChosen.contains($0.id) && $0.busy == nil } }

    func removeJunk() {
        let list = chosenJunk
        guard !list.isEmpty, junkStep == nil else { return }
        let folders = list.contains { $0.kind == .folder }, others = list.contains { $0.kind != .folder }
        let alert = NSAlert()
        alert.messageText = "Убрать \(Format.bytes(Double(list.reduce(0) { $0 + $1.bytes }), base: 1000))?"
        var text = list.prefix(12).map { "• \($0.title), \(Format.bytes(Double($0.bytes), base: 1000))" }
        if list.count > 12 { text.append("и ещё \(list.count - 12)") }
        if folders { text.append("\nПапки из Корзины можно вернуть, но место освободится, только когда вы её очистите.") }
        if others { text.append("\nСимуляторы и образы Docker удаляются сразу, вернуть их нельзя.") }
        alert.informativeText = text.joined(separator: "\n")
        if folders { alert.addButton(withTitle: others ? "Папки в Корзину, остальное удалить" : "В Корзину") }
        alert.addButton(withTitle: folders ? "Удалить всё насовсем" : "Удалить насовсем").hasDestructiveAction = true
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] r in
            let last: NSApplication.ModalResponse = folders ? .alertThirdButtonReturn : .alertSecondButtonReturn
            guard r != last, r == .alertFirstButtonReturn || r == .alertSecondButtonReturn else { return }
            self?.remove(list, toTrash: folders && r == .alertFirstButtonReturn)
        }
        if let w = keyWindow(), w.isVisible { alert.beginSheetModal(for: w, completionHandler: answer) } else { answer(alert.runModal()) }
    }

    private func remove(_ list: [Junk], toTrash: Bool) {
        junkStep = "Убираю"
        Task {
            let failed = await Task.detached(priority: .utility) { () -> [String: String] in
                let engine = list.contains { $0.kind == .dockerImages || $0.kind == .dockerCache } ? Docker(socket: Docker.findSocket()) : nil
                var failed: [String: String] = [:]
                for j in list { if let why = Storage.remove(j, toTrash: toTrash, engine: engine) { failed[j.id] = why } }
                return failed
            }.value
            let gone = Set(list.map(\.id)).subtracting(failed.keys)
            let freed = Format.bytes(Double(list.filter { gone.contains($0.id) }.reduce(0) { $0 + $1.bytes }), base: 1000)
            junk = junk?.map { s in
                var s = s
                s.items.removeAll { gone.contains($0.id) }
                return s
            }.filter { !$0.items.isEmpty }
            junkChosen.subtract(gone)
            junkStep = nil
            if let bad = list.first(where: { failed[$0.id] != nil }) { say("«\(bad.title)» убрать не получилось: \(failed[bad.id]!)") }
            else { say(toTrash ? "Убрано \(freed). Место освободится, когда очистите Корзину." : "Освобождено около \(freed)") }
        }
    }

    // MARK: Containers

    /// Only with the table on the screen and an engine running, and at its own pace: the engine must not be kept awake for nothing.
    private func lookIntoContainers() {
        guard snapshot.procs.contains(where: Docker.isEngine) else {
            docker = nil
            if containers != nil { containers = nil }
            return
        }
        let blamed = tab == .now && streaks.contains { s in s.cpu >= 80 && rows.contains { $0.name == s.name && Docker.isEngine($0.main) } }
        guard tab == .processes || blamed, !dockerBusy, Date().timeIntervalSince(dockerAt) >= (blamed ? 10 : 3) else { return }
        dockerBusy = true
        dockerAt = Date()
        let known = docker
        dockerQueue.async { [weak self] in
            let engine = known ?? Docker(socket: Docker.findSocket())
            var list = engine.sample()
            if known == nil, list != nil {
                // A share needs two looks; the first answer should already have it.
                Thread.sleep(forTimeInterval: 1)
                list = engine.sample()
            }
            let result = list
            Task { @MainActor in
                guard let self else { return }
                self.dockerBusy = false
                // Forgotten when silent, so that the socket is looked for again.
                self.docker = result == nil ? nil : engine
                if self.onScreen, self.containers != result { self.containers = result }
            }
        }
    }

    /// Shown right in the row of OrbStack or Docker.
    var culprit: String? {
        guard let top = containers?.first, top.cpu >= 1 else { return nil }
        return "\(top.name) \(Format.percent(top.cpu, digits: 0))"
    }

    func perform(_ action: Docker.Action, on c: Container) {
        guard let engine = docker, busyContainers.insert(c.id).inserted else { return }
        Task {
            // Not on the queue of the samples: stopping may take ten seconds.
            let result = await Task.detached { Result { try engine.perform(action, on: c) } }.value
            busyContainers.remove(c.id)
            switch result {
            case .success: say(action == .stop ? "«\(c.name)» остановлен. Вернуть: docker start \(c.name)" : "«\(c.name)» перезапущен")
            case .failure(KillError.gone): say("«\(c.name)» уже не работает")
            case .failure(KillError.failed(let why)): say("«\(c.name)»: \(why)")
            case .failure(let error): say("«\(c.name)»: \(error)")
            }
            dockerAt = .distantPast
            wake()
        }
    }

    /// The window is gone: give back what only it needed.
    func leaveScreen() {
        series = [:]
        leaders = [:]
        abouts = [:]
        histories = [:]
        rows = []
        visible = []
        ports = []
        containers = nil
        docker = nil
        junk = nil
        junkChosen = []
        findings = []
        totals = nil
        scan = Scan()
        scanAt = .distantPast
        advisedAt = .distantPast
        lookedAround = false
        snapshot = Snapshot()
        ready = false
        Icons.forget()
        malloc_zone_pressure_relief(nil, 0)
    }

    func shutDown() {
        loop?.cancel()
        // A frozen program without us could only be revived from Terminal.
        unfreeze(frozen)
        blackBox.save()
    }

    // MARK: Watchdog

    private func askNotifications() {
        guard guardOn, Bundle.main.bundleIdentifier != nil, !UserDefaults.standard.bool(forKey: "noHistory") else { return }
        let center = UNUserNotificationCenter.current()
        let end = UNNotificationAction(identifier: "end", title: "Завершить", options: [.destructive])
        let mute = UNNotificationAction(identifier: "mute", title: "Не следить")
        center.setNotificationCategories([UNNotificationCategory(identifier: "trouble", actions: [end, mute], intentIdentifiers: [])])
        center.requestAuthorization(options: [.alert]) { _, _ in }
    }

    private func notify(_ alert: Watchdog.Alert) {
        let content = UNMutableNotificationContent()
        content.title = alert.proc.name
        content.body = switch alert.trouble {
        case .busy(let minutes): "Уже \(minutes) мин занимает \(Format.percent(alert.proc.cpu, digits: 0)) ядра."
        case .leaking(let grown, _): "За час память выросла на \(Format.bytes(Double(grown))) и продолжает расти, сейчас \(Format.bytes(Double(alert.proc.memory)))."
        }
        content.categoryIdentifier = "trouble"
        content.userInfo = ["id": alert.proc.id, "name": alert.proc.name]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: alert.proc.id, content: content, trigger: nil))
    }

    func answer(action: String, id: String, name: String) async {
        if action == "mute" { muted.insert(name) }
        else if action == "end" {
            // The number may belong to another process by now, the start time tells.
            let sampler = sampler
            let snap = await withCheckedContinuation { done in queue.async { done.resume(returning: sampler.sample(full: false)) } }
            if let p = snap.procs.first(where: { $0.id == id }) { stop(p, force: false) }
        } else { openWindow() }
    }

    // MARK: Freezing and taming

    var freezable: [Row] {
        Grouping.sort(Grouping.rows(snapshot.procs, grouped: true).filter { r in
            r.isGroup && r.main.appPath != Bundle.main.bundlePath && Killer.canFreeze(r.main)
                && NSRunningApplication(processIdentifier: r.main.pid)?.activationPolicy == .regular
        }, by: .memory, descending: true)
    }

    func setFree(_ path: String, _ on: Bool) { if on { freeList.insert(path) } else { freeList.remove(path) } }

    func freeMac() {
        let rows = freezable.filter { freeList.contains($0.main.appPath ?? "") && !$0.main.stopped }
        guard !rows.isEmpty else { return say("Программы из списка сейчас не запущены") }
        freeze(rows)
        say("Заморожено программ: \(rows.count). Вернуть можно в разделе «Освободить».")
    }

    func freeze(_ rows: [Row]) {
        if let r = rows.first(where: { !Killer.canFreeze($0.main) }) { return say("«\(r.name)» — часть системы, её замораживать опасно") }
        // Helpers that belong to the system are left alone.
        let procs = rows.flatMap { r in [r.main] + r.procs.filter { $0.id != r.main.id && Killer.canFreeze($0) } }
        let names = Dictionary(rows.flatMap { r in r.procs.map { ($0.id, r.name) } }) { a, _ in a }
        for p in procs where !p.stopped {
            do {
                try Killer.send(.pause, to: p)
                frozen.append(Frozen(pid: p.pid, start: p.startUs, name: names[p.id] ?? p.name))
            } catch { continue }
        }
        wake()
    }

    func unfreeze(_ list: [Frozen]) {
        // Helpers first, so that the program wakes with everything it needs.
        for f in list.reversed() { try? Killer.send(.resume, to: ProcInfo(pid: f.pid, uid: getuid(), startUs: f.start)) }
        frozen.removeAll { list.contains($0) }
        wake()
    }

    func resume(_ rows: [Row]) {
        let ids = Set(rows.flatMap { $0.procs.map(\.id) })
        unfreeze(frozen.filter { ids.contains("\($0.pid)-\($0.start)") })
        // Those stopped by someone else, for example in a terminal.
        for p in rows.flatMap(\.procs) where p.stopped { try? Killer.send(.resume, to: p) }
        wake()
    }

    func tame(_ rows: [Row], _ on: Bool) {
        var done = 0
        for p in rows.flatMap(\.procs) where Killer.canFreeze(p) { if (try? Killer.tame(p, on)) != nil { done += 1 } }
        if done == 0 { say("Усмирять можно только свои программы, не части системы") }
        else { say(on ? "«\(rows[0].name)» переведена на экономные ядра" : "«\(rows[0].name)» снова работает в полную силу") }
        wake()
    }

    private let preselect = UserDefaults.standard.integer(forKey: "preselect")

    private func regroup(record: Bool = false) {
        rows = Grouping.rows(snapshot.procs, grouped: grouped)
        if record {
            var next: [String: History] = [:]
            for r in rows {
                var h = histories[r.id] ?? History()
                h.add(r.cpu, r.memory)
                next[r.id] = h
            }
            histories = next
        }
        arrange()
    }

    private func arrange() {
        let me = getuid()
        let query = search.trimmingCharacters(in: .whitespaces)
        let filtered = rows.filter { r in
            switch scope {
            case .all: break
            case .mine: if r.main.uid != me { return false }
            case .others: if r.main.uid == me { return false }
            }
            if query.isEmpty { return true }
            return r.name.localizedCaseInsensitiveContains(query)
                || r.procs.contains { $0.name.localizedCaseInsensitiveContains(query) || "\($0.pid)" == query }
        }
        visible = Grouping.sort(filtered, by: sort, descending: descending)
        let kept = selection.intersection(visible.map(\.id))
        if kept != selection { selection = kept }
    }

    func setSort(_ metric: Metric, descending: Bool? = nil) {
        sort = metric
        self.descending = descending ?? (metric != .name && metric != .user && metric != .pid)
        arrange()
    }

    /// What a program is, in plain words. Looked up once: for apps it reads a file.
    func about(_ row: Row) -> String {
        let key = row.main.appPath.flatMap { row.isGroup ? $0 : nil } ?? row.name + row.main.path
        if let a = abouts[key] { return a }
        let a = Explain.about(row)
        abouts[key] = a
        return a
    }

    func sentence(_ row: Row) -> String {
        let what = about(row)
        let first = String(what.prefix(1)).uppercased() + String(what.dropFirst())
        return first + (Killer.canFreeze(row.main) ? "." : ". Это часть системы, закрывать не стоит.")
    }

    var selectedRows: [Row] { visible.filter { selection.contains($0.id) } }

    func top(_ metric: Metric, _ count: Int) -> [Row] {
        Array(Grouping.sort(Grouping.rows(snapshot.procs, grouped: true), by: metric, descending: true).prefix(count))
    }

    func proc(_ pid: Int32) -> ProcInfo? { snapshot.procs.first { $0.pid == pid } }

    // MARK: Stopping

    /// Polite stop: the app may ask to save. Forced stop takes the app with all its helpers.
    func stop(_ targets: [Row], force: Bool) {
        guard !targets.isEmpty else { return }
        if let why = targets.lazy.compactMap({ $0.procs.lazy.compactMap(Killer.forbidden).first }).first { return say(why) }
        let warnings = Array(Set(targets.flatMap { $0.procs.compactMap(Killer.warning) })).sorted()
        let run = { [weak self] in self?.perform(targets, force: force) }
        guard force || !warnings.isEmpty || targets.count > 1 else { return run()! }
        let what = targets.count == 1 ? "«\(targets[0].name)»" : "выбранное: \(targets.count)"
        let count = targets.reduce(0) { $0 + $1.procs.count }
        var text = warnings
        if force { text.insert("Несохранённые данные пропадут." + (count > targets.count ? " Процессов: \(count)." : ""), at: 0) }
        ask((force ? "Убить " : "Завершить ") + what + "?", text.joined(separator: "\n\n"), button: force ? "Убить" : "Завершить") { run() }
    }

    private func ask(_ title: String, _ text: String, button: String, _ run: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button).hasDestructiveAction = true
        alert.addButton(withTitle: "Отмена").keyEquivalent = "\u{1b}"
        if let w = keyWindow(), w.isVisible { alert.beginSheetModal(for: w) { if $0 == .alertFirstButtonReturn { run() } } }
        else {
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { run() }
        }
    }

    func stop(_ p: ProcInfo, force: Bool) {
        stop([Row(id: p.id, name: p.name, main: p, procs: [p], isGroup: false)], force: force)
    }

    private func perform(_ targets: [Row], force: Bool) {
        var list: [ProcInfo] = []
        for row in targets {
            if force {
                // The main process goes first, otherwise it restarts its helpers.
                list += [row.main] + row.procs.filter { $0.id != row.main.id }
            } else if row.isGroup, Killer.isAlive(row.main), let app = NSRunningApplication(processIdentifier: row.main.pid), app.terminate() {
                watch([row.main], name: row.name)
            } else {
                list.append(row.main)
            }
        }
        if !list.isEmpty { send(force ? .kill : .terminate, list, name: targets.count == 1 ? targets[0].name : "Процессы") }
    }

    func send(_ signal: Signal, _ procs: [ProcInfo], name: String) {
        var needAdmin: [ProcInfo] = []
        var sent: [ProcInfo] = []
        for p in procs {
            do {
                try Killer.send(signal, to: p)
                sent.append(p)
            } catch KillError.needsAdmin {
                needAdmin.append(p)
            } catch KillError.gone {
                continue
            } catch KillError.forbidden(let why) {
                say(why)
            } catch {
                say("Не получилось: \(error)")
            }
        }
        let stops = signal == .kill || signal == .terminate
        if needAdmin.isEmpty {
            if stops { watch(sent, name: name) } else { refresh() }
            return
        }
        Task {
            let admin = needAdmin
            let result = await Task.detached { Result { try Killer.sendAsAdmin(signal, to: admin) } }.value
            switch result {
            case .success: if stops { watch(sent + admin, name: name) }
            case .failure(KillError.cancelled): say("Отменено")
            case .failure(KillError.gone): say("\(name): процесс уже завершён")
            case .failure(KillError.failed(let why)): say("Не получилось: \(why)")
            case .failure(let error): say("Не получилось: \(error)")
            }
        }
    }

    /// Says "stopped" only after the processes are really gone.
    private func watch(_ procs: [ProcInfo], name: String) {
        Task {
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(250))
                if !procs.contains(where: Killer.isAlive) {
                    say("\(name): завершено")
                    return refresh()
                }
            }
            say("\(name) не закрывается. Возможно, ждёт сохранения, или нажмите «Убить».")
        }
    }

    func refresh() { wake() }

    func say(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { message = nil }
        }
    }
}

@MainActor
enum Icons {
    private static var cache: [String: NSImage] = [:]
    static func forget() { cache = [:] }
    static func icon(_ p: ProcInfo) -> NSImage {
        let key = p.appPath ?? ""
        if let i = cache[key] { return i }
        // Newer Xcode may keep the simulator elsewhere, and a blank sheet of paper says nothing.
        // Reading an icon unpacks sizes up to 1024 points; the pool lets them go at once and not when the screen is drawn.
        let image = autoreleasepool {
            p.appPath.map { FileManager.default.fileExists(atPath: $0) ? small($0) : NSImage(systemSymbolName: "iphone", accessibilityDescription: nil)! }
                ?? NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!
        }
        cache[key] = image
        return image
    }

    /// The system's icon carries sizes up to 1024 points; only a small copy is kept.
    private static func small(_ path: String) -> NSImage {
        let full = NSWorkspace.shared.icon(forFile: path)
        let size = NSSize(width: 36, height: 36)
        let copy = NSImage(size: size)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 72, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return full }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        full.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        copy.addRepresentation(rep)
        return copy
    }
}

extension Metric {
    var title: String {
        switch self {
        case .name: "Процесс"
        case .cpu: "Процессор"
        case .memory: "Память"
        case .gpu: "GPU"
        case .disk: "Диск"
        case .network: "Сеть"
        case .watts: "Энергия"
        case .threads: "Потоки"
        case .pid: "PID"
        case .user: "Владелец"
        }
    }

    var hint: String {
        switch self {
        case .cpu: "100% — одно полностью занятое ядро, поэтому бывает больше 100%"
        case .memory: "Для чужих и системных процессов это приблизительное значение"
        case .gpu: "Доля времени, когда видеоядро работало на этот процесс"
        case .disk: "Чтение и запись. Для системных процессов macOS этого не сообщает"
        case .network: "Приём и отправка"
        case .watts: "Мощность, которую процесс берёт у процессора"
        default: title
        }
    }

    var color: NSColor {
        switch self {
        case .cpu: .systemBlue
        case .memory: .systemPurple
        case .gpu: .systemGreen
        case .disk: .systemOrange
        case .network: .systemTeal
        case .watts: .systemRed
        default: .secondaryLabelColor
        }
    }

    func text(_ row: Row) -> String {
        switch self {
        case .name: row.name
        case .cpu: row.cpu < 0.05 ? "0" : Format.percent(row.cpu)
        case .memory: Format.bytes(Double(row.memory))
        case .gpu: row.gpu < 0.05 ? "–" : Format.percent(row.gpu)
        case .disk: row.disk < 1 ? "–" : Format.rate(row.disk)
        case .network: row.network < 1 ? "–" : Format.rate(row.network)
        case .watts: row.watts < 0.005 ? "–" : Format.watts(row.watts)
        case .threads: row.threads == 0 ? "–" : "\(row.threads)"
        case .pid: "\(row.main.pid)"
        case .user: row.main.user
        }
    }
}
