import HogCore
import SwiftUI

struct RootView: View {
    @ObservedObject var store: Store

    var body: some View {
        let look = Look.named(store.lookID)
        VStack(spacing: 0) {
            Header(store: store)
            switch store.tab {
            case .now: NowView(store: store)
            case .processes: ProcessesView(store: store)
            case .history: HistoryView(store: store)
            case .system: SystemView(store: store)
            case .disk: DiskView(store: store)
            case .ports: PortsView(store: store)
            case .free: FreeView(store: store)
            case .settings: SettingsView(store: store)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ink(look.onWindow)
        .tint(look.custom ? look.accent.ui : nil)
        .environment(\.look, look)
        .font(.ui(12.5))
        .background { WindowBackground().environment(\.look, look).ignoresSafeArea() }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 900, minHeight: 560)
        .overlay(alignment: .bottom) {
            if let text = store.message {
                Text(text).padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: .capsule)
                    .overlay(Capsule().strokeBorder(.separator))
                    .shadow(radius: 8, y: 2)
                    .padding(.bottom, 20)
                    .onTapGesture { store.message = nil }
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: store.message)
    }
}

/// Replaces the title bar; the space on the left is for the window's own buttons.
struct Header: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: 12) {
            Segments(label: "Раздел", options: [(Tab.now, "Сейчас"), (.processes, "Процессы"), (.history, "История"), (.system, "Система"), (.disk, "Диск"), (.ports, "Порты"), (.free, "Освободить"), (.settings, "Настройки")],
                     value: Binding(get: { store.tab }, set: { store.tab = $0 }), large: true)
            Spacer()
            Menu {
                Picker("Оформление", selection: Binding(get: { store.lookID }, set: { store.lookID = $0 })) {
                    ForEach(LookID.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Оформление", systemImage: "paintpalette").labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).fixedSize().tint(look.onWindow.main.ui)
            .help("Оформление")
            Button { store.paused.toggle() } label: {
                Image(systemName: store.paused ? "play.fill" : "pause.fill").frame(width: 24, height: 24).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(store.paused ? "Продолжить обновление" : "Остановить обновление")
            .accessibilityLabel(store.paused ? "Продолжить обновление" : "Остановить обновление")
        }
        .padding(.leading, 88).padding(.trailing, 14)
        .frame(height: 50)
    }
}

struct ProcessesView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 0) {
            Cards(store: store).padding(.horizontal, 14).padding(.bottom, 12)
            HStack(spacing: 12) {
                SearchField(prompt: "Имя или PID", text: $store.search).frame(minWidth: 120, maxWidth: 220)
                Segments(label: "Чьи", options: [(Scope.all, "Все"), (.mine, "Мои"), (.others, "Системные")],
                         value: Binding(get: { store.scope }, set: { store.scope = $0 }))
                Toggle(isOn: Binding(get: { store.grouped }, set: { store.grouped = $0 })) {
                    Text("По приложениям").font(look.font(12)).lineLimit(1).foregroundStyle(.primary)
                }
                .help("Приложение и все его процессы одной строкой")
                Spacer(minLength: 0)
                ActionButton(title: "Завершить") { store.stop(store.selectedRows, force: false) }
                    .disabled(store.selection.isEmpty)
                    .help("Попросить закрыться, как ⌘Q. Клавиша Delete")
                ActionButton(title: "Убить", danger: true) { store.stop(store.selectedRows, force: true) }
                    .disabled(store.selection.isEmpty)
                    .help("Остановить сразу, без сохранения. ⌥Delete")
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
            sheet
            HStack {
                Text("Процессов: \(store.snapshot.procs.count)")
                if store.selection.count > 1 { Text("Выбрано: \(store.selection.count)") }
                Spacer()
                if store.paused { Text("Обновление остановлено").fontWeight(.bold).foregroundStyle(.primary) }
                Text("Сам Hogwatch: \(Format.percent(store.snapshot.ownCpu)) ядра, \(Format.bytes(Double(store.snapshot.ownMemory)))")
                    .help("Вместе с системными утилитами, которые он запускает")
                Text("Mac работает \(Format.duration(ProcessInfo.processInfo.systemUptime))")
            }
            .font(look.font(11)).dim().monospacedDigit()
            .padding(.horizontal, 14).padding(.vertical, 6)
        }
    }

    @ViewBuilder private var sheet: some View {
        let chosen = store.selection.count == 1 ? store.selectedRows.first : nil
        if look.floatingTable {
            HStack(spacing: 12) {
                table.clipShape(.rect(cornerRadius: look.corner)).surface()
                if let chosen { Inspector(store: store, row: chosen).frame(width: 290).surface() }
            }
            .padding(.horizontal, 14)
        } else {
            HStack(spacing: 0) {
                table
                if let chosen {
                    Inspector(store: store, row: chosen).frame(width: 290)
                        .ink(look.onPanel)
                        .background(look.custom ? look.panel.ui : .clear)
                }
            }
            .overlay(alignment: .top) { look.line.ui.frame(height: 1) }
            .overlay(alignment: .bottom) { look.line.ui.frame(height: 1) }
        }
    }

    private var table: some View {
        ZStack {
            ProcessTable(store: store, look: look)
            if !store.ready { ProgressView("Собираю данные").ink(look.onTable) }
            else if store.visible.isEmpty {
                ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass", description: Text("Измените поиск или фильтр")).ink(look.onTable)
            }
        }
    }
}

struct Inspector: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    let row: Row

    var body: some View {
        let p = row.main
        let history = store.histories[row.id] ?? History()
        let pids = Set(row.procs.map(\.pid))
        let ports = store.ports.filter { pids.contains($0.pid) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(nsImage: Icons.icon(p)).resizable().scaledToFit().frame(width: 36, height: 36)
                    VStack(alignment: .leading) {
                        Text(row.name).font(.ui(13.5, .semibold)).lineLimit(2)
                        Text(row.procs.count > 1 ? "процессов: \(String(row.procs.count))" : "PID \(String(p.pid))").font(.ui(10.5)).dim()
                    }
                }
                Text(store.sentence(row))
                    .font(.ui(12)).fixedSize(horizontal: false, vertical: true)
                if Docker.isEngine(p) { containers }
                chart("Процессор", Format.percent(row.cpu), history.cpu, .cpu)
                chart("Память", Format.bytes(Double(row.memory)), history.memory, .memory)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    line("PID", "\(p.pid)")
                    line("Запустил", store.proc(p.ppid).map { "\($0.name) (\(p.ppid))" } ?? "\(p.ppid)")
                    line("Владелец", p.user)
                    if row.watts > 0.005 { line("Энергия", Format.watts(row.watts)) }
                    if p.startUs > 0 { line("Работает", Format.duration(max(0, Date().timeIntervalSince1970 - Double(p.startUs) / 1e6))) }
                    if !ports.isEmpty { line("Порты", Array(Set(ports.map(\.port))).sorted().map(String.init).joined(separator: ", ")) }
                }
                .font(.ui(12))
                if Killer.canFreeze(p) {
                    HStack {
                        if p.stopped { ActionButton(title: "Продолжить", small: true) { store.resume([row]) } }
                        else { ActionButton(title: "Приостановить", small: true) { store.freeze([row]) } }
                        if p.tamed { ActionButton(title: "Полная скорость", small: true) { store.tame([row], false) } }
                        else { ActionButton(title: "Усмирить", small: true) { store.tame([row], true) }.help("Перевести на экономные ядра: программа работает, но не мешает") }
                    }
                }
                if !p.path.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Файл").font(.ui(10.5)).dim()
                        Text(p.path).font(.caption.monospaced()).textSelection(.enabled).lineLimit(5)
                        ActionButton(title: "Показать в Finder", small: true) { store.reveal([row]) }
                    }
                }
                if p.limited {
                    Text("Процесс не ваш, поэтому память приблизительная, а диск и энергию macOS не показывает.")
                        .font(.ui(10.5)).dim()
                }
                if row.procs.count > 1 { members }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var containers: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Контейнеры").font(look.font(12, .bold))
            if let list = store.containers {
                if list.isEmpty { Text("Ни один контейнер не запущен").font(.ui(10.5)).dim() }
                ForEach(list) { c in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(c.name).font(look.font(12, .semibold)).lineLimit(1)
                            Spacer()
                            Text(Format.percent(c.cpu)).font(look.font(12, .semibold)).monospacedDigit()
                        }
                        HStack(spacing: 6) {
                            Text((c.paused ? "на паузе, " : "") + Format.bytes(Double(c.memory))).font(.ui(10.5)).dim().monospacedDigit()
                            Spacer()
                            if store.busyContainers.contains(c.id) { ProgressView().controlSize(.small) }
                            else {
                                ActionButton(title: "Перезапустить", small: true) { store.perform(.restart, on: c) }
                                ActionButton(title: "Стоп", danger: true, small: true) { store.perform(.stop, on: c) }
                            }
                        }
                    }
                    .help(c.image + (c.project.isEmpty ? "" : ", проект \(c.project)"))
                }
                // The machine's own work: file sharing, network, Linux itself.
                let rest = max(0, row.cpu - list.reduce(0) { $0 + $1.cpu })
                HStack {
                    Text("Сама виртуальная машина").dim()
                    Spacer()
                    Text(Format.percent(rest)).monospacedDigit()
                }
                .font(.ui(10.5))
                .help("Файлы, сеть и Linux внутри. Если здесь много, а контейнеры спокойны, перезапустите \(row.name).")
            } else {
                Text("Смотрю, что внутри. Если список не появится, движок Docker не отвечает.").font(.ui(10.5)).dim()
            }
        }
    }

    private var members: some View {
        let list = row.procs.sorted { ($0.memory, $0.pid) > ($1.memory, $1.pid) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Процессы внутри").font(.ui(10.5)).dim()
            ForEach(list) { p in
                HStack(spacing: 6) {
                    VStack(alignment: .leading) {
                        Text(p.name).font(.ui(10.5)).lineLimit(1)
                        Text("\(String(p.pid)), \(Format.percent(p.cpu)), \(Format.bytes(Double(p.memory)))").font(.ui(10)).dim().monospacedDigit()
                    }
                    Spacer()
                    KillButton(name: p.name) { store.stop(p, force: true) }
                }
                .help(Explain.about(p) + "\n" + p.path)
            }
        }
    }

    private func chart(_ title: String, _ value: String, _ values: [Float], _ metric: Metric) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.ui(10.5)).dim()
                Spacer()
                Text(value).font(.ui(12, .medium)).monospacedDigit()
            }
            Chart(values: values.map(Double.init), color: look.bar(metric).ui).frame(height: 33)
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).dim()
            Text(value).textSelection(.enabled).lineLimit(2)
        }
    }
}

struct KillButton: View {
    let name: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).dim().frame(width: 20, height: 20).contentShape(.rect) }
            .buttonStyle(.plain)
            .help("Убить «\(name)»")
            .accessibilityLabel("Убить \(name)")
    }
}

struct Panel<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.ui(13.5, .semibold))
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .surface()
    }
}

struct SystemView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        let s = store.snapshot.system
        ScrollView {
            VStack(spacing: 12) {
                Panel(title: "Ядра процессора") {
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(Array(s.cores.enumerated()), id: \.offset) { i, v in
                            VStack(spacing: 4) {
                                GeometryReader { g in
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: min(4, look.corner)).fill(look.onPanel.main.ui.opacity(0.12))
                                        RoundedRectangle(cornerRadius: min(4, look.corner)).fill(tone(.cpu)).frame(height: max(2, g.size.height * v / 100))
                                    }
                                }
                                .frame(height: 80)
                                Text("\(Int(v))%").font(.ui(10)).dim().monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                            }
                            .frame(maxWidth: 48)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Ядро \(i + 1): \(Int(v))%")
                        }
                    }
                    if s.load.count == 3 {
                        Text("Очередь задач за 1, 5 и 15 минут: " + s.load.map { String(format: "%.2f", $0).replacingOccurrences(of: ".", with: ",") }.joined(separator: " / "))
                            .font(.ui(12)).dim().monospacedDigit()
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    Panel(title: "Память") { memory(s.memory) }
                    Panel(title: "Температура и вентиляторы") {
                        fact("Процессор", s.cpuTemp.map(Format.celsius) ?? "нет данных")
                        if let t = s.gpuTemp { fact("GPU", Format.celsius(t)) }
                        if let t = s.ssdTemp { fact("Диск", Format.celsius(t)) }
                        if let t = s.battery?.celsius { fact("Батарея", Format.celsius(t)) }
                        ForEach(Array(s.fans.enumerated()), id: \.offset) { i, v in
                            fact("Вентилятор \(i + 1)", v < 1 ? "стоит" : "\(Int(v)) об/мин")
                        }
                        fact("Нагрев", thermal(s.thermal))
                    }
                }
                if !store.energy.isEmpty {
                    Panel(title: "Кто тратит энергию с запуска Hogwatch") {
                        ForEach(store.energy, id: \.name) { e in
                            let now = store.rows.first { $0.name == e.name }?.watts ?? 0
                            HStack(spacing: 10) {
                                Text(e.name).lineLimit(1).frame(width: 200, alignment: .leading)
                                GeometryReader { g in tone(.watts).frame(width: max(2, g.size.width * e.wh / max(store.energy[0].wh, 1e-9))) }.frame(height: 6)
                                Text("сейчас \(Format.watts(now))").dim().frame(width: 110, alignment: .trailing)
                                Text(e.wh < 1 ? "\(Int((e.wh * 1000).rounded())) мВт·ч" : Format.watts(e.wh) + "·ч").frame(width: 90, alignment: .trailing)
                            }
                            .font(.ui(12)).monospacedDigit()
                        }
                        Text("Считается энергия процессора, без экрана и GPU.").font(.ui(10.5)).dim()
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    Panel(title: "Диски") {
                        ForEach(s.volumes) { v in
                            let used = Double(v.total - v.available)
                            VStack(alignment: .leading, spacing: 4) {
                                fact(v.name, "свободно \(Format.bytes(Double(v.available), base: 1000)) из \(Format.bytes(Double(v.total), base: 1000))")
                                ProgressView(value: min(1, max(0, used / Double(v.total)))).tint(used / Double(v.total) > 0.9 ? Color.red : tone(.disk))
                            }
                        }
                    }
                    if let b = s.battery {
                        Panel(title: "Батарея") {
                            fact("Заряд", "\(b.percent)%")
                            fact("Состояние", b.charging ? "заряжается" : (b.plugged ? "от сети" : "от батареи"))
                            if let m = b.minutesLeft { fact(b.charging ? "До полной" : "Осталось", Format.duration(Double(m) * 60)) }
                            if abs(b.watts) > 0.05 { fact(b.watts > 0 ? "Зарядка" : "Расход", Format.watts(abs(b.watts))) }
                            if let h = b.health { fact("Ёмкость от новой", Format.percent(h, digits: 0)) }
                            fact("Циклы", "\(b.cycles)")
                        }
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func tone(_ m: Metric) -> Color { look.bar(m).ui }

    @ViewBuilder private func memory(_ m: MemoryInfo) -> some View {
        let shades: [Color] = look.custom
            ? [tone(.memory), tone(.memory).opacity(0.7), tone(.memory).opacity(0.45), look.onPanel.main.ui.opacity(0.35), look.onPanel.main.ui.opacity(0.14)]
            : [.purple, .indigo, .pink, .gray, .gray.opacity(0.3)]
        let parts: [(String, UInt64, Color)] = [
            ("Программы", m.app, shades[0]), ("Система", m.wired, shades[1]), ("Сжатая", m.compressed, shades[2]), ("Кэш файлов", m.cached, shades[3]), ("Свободно", m.free, shades[4]),
        ]
        let sum = max(1, parts.reduce(0.0) { $0 + Double($1.1) })
        GeometryReader { g in
            HStack(spacing: 1) {
                ForEach(parts, id: \.0) { p in
                    let width: CGFloat = max(0, g.size.width - 4) * CGFloat(Double(p.1) / sum)
                    Rectangle().fill(p.2).frame(width: width)
                }
            }
        }
        .frame(height: 14).clipShape(.rect(cornerRadius: 4)).accessibilityHidden(true)
        ForEach(parts, id: \.0) { p in
            HStack {
                Circle().fill(p.2).frame(width: 8, height: 8)
                fact(p.0, Format.bytes(Double(p.1)))
            }
        }
        fact("Подкачка с диска", Format.bytes(Double(m.swapUsed)))
        fact("Нехватка памяти", m.pressure >= 4 ? "сильная" : (m.pressure >= 2 ? "есть" : "нет"))
    }

    private func thermal(_ t: ProcessInfo.ThermalState) -> String {
        switch t {
        case .nominal: "нормальный"
        case .fair: "повышенный"
        case .serious: "сильный, Mac замедляется"
        case .critical: "критический"
        @unknown default: "неизвестно"
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).dim().lineLimit(1)
            Spacer()
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.ui(12))
        .accessibilityElement(children: .combine)
    }
}

struct PortsView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    @State private var search = ""

    var body: some View {
        let list = store.ports.filter { search.isEmpty || "\($0.port)".hasPrefix(search) || name($0).localizedCaseInsensitiveContains(search) }
        VStack(spacing: 0) {
            HStack {
                SearchField(prompt: "Порт или имя", text: $search).frame(maxWidth: 220)
                Spacer()
                Text("Только ваши процессы: чужие macOS не показывает").font(.ui(10.5)).dim()
            }
            .padding(.horizontal, 14).padding(.bottom, 12)
            if list.isEmpty {
                ContentUnavailableView(search.isEmpty ? "Никто не слушает порты" : "Ничего не найдено", systemImage: "network")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(list) { p in row(p) }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 14)
                }
            }
        }
        .onAppear { store.refresh() }
    }

    private func row(_ p: PortInfo) -> some View {
        HStack(spacing: 12) {
            Text(String(p.port)).font(look.font(17, .bold)).monospacedDigit().frame(width: 64, alignment: .trailing)
            if let proc = store.proc(p.pid) { Image(nsImage: Icons.icon(proc)).resizable().scaledToFit().frame(width: 20, height: 20) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name(p)).lineLimit(1)
                Text("PID \(String(p.pid)), \(p.address == "*" ? "открыт для сети" : p.address)").font(.ui(10.5)).dim()
            }
            Spacer()
            if let proc = store.proc(p.pid) {
                ActionButton(title: "Завершить", small: true) { store.stop(proc, force: false) }
                ActionButton(title: "Убить", danger: true, small: true) { store.stop(proc, force: true) }
            }
        }
        .padding(10)
        .surface()
    }

    private func name(_ p: PortInfo) -> String { store.proc(p.pid)?.name ?? p.command }
}
