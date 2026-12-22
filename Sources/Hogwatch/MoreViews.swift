import HogCore
import ServiceManagement
import SwiftUI

/// The black box: go back in time and see who was to blame.
struct HistoryView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    @AppStorage("historyHours") private var hours = 1
    @State private var chosen: Date?

    var body: some View {
        // Recomputed with every new record, not with every update of the screen.
        let to = store.historyAt
        let from = to.addingTimeInterval(-Double(hours) * 3600)
        let points = store.blackBox.series(from: from, to: to, count: 240)
        let peak = points.compactMap { $0 }.max { $0.cpu < $1.cpu }
        let time = chosen.flatMap { $0 >= from ? $0 : nil } ?? peak?.time ?? to
        let moment = store.blackBox.moment(at: time)
        ScrollView {
            VStack(spacing: 12) {
                HStack {
                    Segments(label: "Период", options: [(1, "1 час"), (6, "6 часов"), (24, "Сутки")], value: $hours)
                    Spacer()
                    ActionButton(title: "Самый тяжёлый момент") { chosen = peak?.time }.disabled(peak == nil)
                    ActionButton(title: "◀") { chosen = time.addingTimeInterval(-10) }.accessibilityLabel("На десять секунд раньше")
                    ActionButton(title: "▶") { chosen = min(to, time.addingTimeInterval(10)) }.accessibilityLabel("На десять секунд позже")
                }
                Panel(title: "Загрузка") {
                    chart(points, from: from, to: to, time: time).frame(height: 170)
                    HStack {
                        Text(from.formatted(date: .omitted, time: .shortened))
                        Spacer()
                        legend("Процессор", tone(.cpu), dashed: false)
                        legend("Память", look.onPanel.main.ui.opacity(0.7), dashed: true)
                        Spacer()
                        Text(to.formatted(date: .omitted, time: .shortened))
                    }
                    .font(look.font(11)).dim().monospacedDigit()
                }
                if let moment {
                    HStack(alignment: .top, spacing: 12) {
                        Panel(title: "\(moment.time.formatted(date: .omitted, time: .standard)), процессор \(Format.percent(moment.cpu, digits: 0))" + (moment.celsius.map { ", \(Format.celsius($0))" } ?? "")) {
                            list(moment.byCpu, .cpu)
                            Text("100% — это одно занятое ядро из \(ProcessInfo.processInfo.activeProcessorCount)").font(.ui(10.5)).dim()
                        }
                        Panel(title: "Память \(Format.percent(moment.memory, digits: 0))") { list(moment.byMemory, .memory) }
                    }
                } else {
                    Panel(title: "Записи пока нет") {
                        Text("Hogwatch записывает загрузку каждые десять секунд, пока запущен, и хранит сутки. Первая запись появится сейчас.").font(look.font(12)).dim()
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private func tone(_ m: Metric) -> Color { look.bar(m).ui }

    private func chart(_ points: [BlackBox.Point?], from: Date, to: Date, time: Date) -> some View {
        GeometryReader { g in
            Canvas { context, size in
                let step = size.width / CGFloat(points.count)
                for part in [0.25, 0.5, 0.75, 1.0] {
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: size.height * (1 - part) + 0.5))
                    grid.addLine(to: CGPoint(x: size.width, y: size.height * (1 - part) + 0.5))
                    context.stroke(grid, with: .color(look.onPanel.main.ui.opacity(0.1)), lineWidth: 1)
                }
                var memory = Path()
                var pen = false
                for (i, p) in points.enumerated() {
                    guard let p else {
                        // With an hour on 240 columns some columns have no record of their own.
                        if i > 0, i + 1 < points.count, points[i - 1] != nil || points[i + 1] != nil { continue }
                        pen = false
                        continue
                    }
                    let h = max(1, size.height * p.cpu / 100)
                    context.fill(Path(CGRect(x: CGFloat(i) * step, y: size.height - h, width: max(1, step - 0.5), height: h)), with: .color(tone(.cpu)))
                    let at = CGPoint(x: (CGFloat(i) + 0.5) * step, y: size.height * (1 - p.memory / 100))
                    if pen { memory.addLine(to: at) } else { memory.move(to: at) }
                    pen = true
                }
                context.stroke(memory, with: .color(look.onPanel.main.ui.opacity(0.7)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                let x = size.width * time.timeIntervalSince(from) / to.timeIntervalSince(from)
                var mark = Path()
                mark.move(to: CGPoint(x: x, y: 0))
                mark.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(mark, with: .color(look.danger.ui), lineWidth: 2)
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                chosen = from.addingTimeInterval(min(1, max(0, v.location.x / g.size.width)) * to.timeIntervalSince(from))
            })
        }
        .accessibilityElement()
        .accessibilityLabel("Загрузка процессора и памяти. Выбрано \(time.formatted(date: .omitted, time: .standard))")
        .help("Нажмите или потяните, чтобы выбрать время")
    }

    private func legend(_ title: String, _ color: Color, dashed: Bool) -> some View {
        HStack(spacing: 5) {
            Rectangle().fill(color).frame(width: 14, height: dashed ? 2 : 8)
            Text(title)
        }
    }

    private func list(_ culprits: [BlackBox.Culprit], _ metric: Metric) -> some View {
        let top = culprits.first?.value ?? 1
        return ForEach(Array(culprits.enumerated()), id: \.offset) { _, c in
            let now = store.rows.first { $0.name == c.name }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(c.name).lineLimit(1)
                        Spacer()
                        Text(metric == .cpu ? Format.percent(c.value) : Format.bytes(c.value)).monospacedDigit()
                    }
                    .font(look.font(12.5, .medium))
                    if let what = now.map(store.about) ?? Explain.about(c.name) { Text(what).font(.ui(10.5)).dim().lineLimit(1) }
                    GeometryReader { g in tone(metric).frame(width: max(2, g.size.width * c.value / max(top, 0.1))) }.frame(height: 4)
                }
                if let now, !Killer.canFreeze(now.main) { Text("система").font(look.font(11)).dim().frame(width: 84).help("Это часть macOS, закрывать не стоит") }
                else if let now { ActionButton(title: "Завершить", small: true) { store.stop([now], force: false) }.frame(width: 84) }
                else { Text("уже закрыт").font(look.font(11)).dim().frame(width: 84) }
            }
        }
    }
}

/// "Free the Mac": freeze a chosen list, later bring everything back.
struct FreeView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        let apps = store.freezable
        let chosen = apps.filter { store.freeList.contains($0.main.appPath ?? "") }
        ScrollView {
            VStack(spacing: 12) {
                Panel(title: store.frozen.isEmpty ? "Освободить Mac" : "Заморожено программ: \(Set(store.frozen.map(\.name)).count)") {
                    Text("Перед игрой или рендером. Отмеченные программы замирают и перестают занимать процессор, а память macOS сжимает по мере надобности. Ничего не закрывается: вторая кнопка возвращает всё как было. Пока программа заморожена, звонки, музыка и загрузки в ней стоят.")
                        .font(look.font(12)).dim().fixedSize(horizontal: false, vertical: true)
                    HStack {
                        ActionButton(title: "Освободить Mac", danger: true) { store.freeMac() }.disabled(chosen.allSatisfy(\.main.stopped))
                        ActionButton(title: "Вернуть всё как было") { store.unfreeze(store.frozen) }.disabled(store.frozen.isEmpty)
                        Spacer()
                        Text("Сейчас занимают: \(Format.percent(chosen.reduce(0) { $0 + $1.cpu })) процессора, \(Format.bytes(Double(chosen.reduce(0) { $0 + $1.memory })))")
                            .font(look.font(12)).dim().monospacedDigit()
                    }
                }
                Panel(title: "Что замораживать") {
                    if apps.isEmpty { Text("Нет открытых программ").dim() }
                    ForEach(apps) { row in
                        let path = row.main.appPath ?? ""
                        HStack(spacing: 10) {
                            Toggle(isOn: Binding(get: { store.freeList.contains(path) }, set: { store.setFree(path, $0) })) {
                                HStack(spacing: 8) {
                                    Image(nsImage: Icons.icon(row.main)).resizable().scaledToFit().frame(width: 20, height: 20)
                                    Text(row.name).lineLimit(1)
                                }
                            }
                            .toggleStyle(.checkbox)
                            Spacer()
                            if row.main.stopped { Text("заморожена").fontWeight(.semibold) }
                            Text("\(Format.percent(row.cpu)), \(Format.bytes(Double(row.memory)))").dim().monospacedDigit()
                        }
                        .font(look.font(12.5))
                    }
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    @State private var atLogin = SMAppService.mainApp.status == .enabled
    @State private var fnAllowed = FnSwitcher.allowed
    @State private var fnDouble = FnSwitcher.systemReacts

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Panel(title: "Оформление") {
                    Segments(label: "Оформление", options: LookID.allCases.map { ($0, $0.title) }, value: Binding(get: { store.lookID }, set: { store.lookID = $0 }))
                }
                Panel(title: "Смена языка по Fn") {
                    toggle("Переключать язык сразу по нажатию Fn", Binding(get: { store.fnSwitch }, set: { store.fnSwitch = $0 }))
                    Text("Короткое нажатие Fn (глобуса) меняет раскладку без паузы. Сочетания вроде Fn+F5 работают как обычно. Набранный текст Hogwatch не видит. Работает, пока Hogwatch в строке меню.").font(look.font(12)).dim()
                    if store.fnSwitch, !fnAllowed {
                        note("Нужно разрешение macOS: «Конфиденциальность и безопасность», раздел «Мониторинг ввода», включите Hogwatch и перезапустите его.",
                             "Открыть настройки", "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
                    }
                    if store.fnSwitch, fnDouble {
                        note("Чтобы язык не переключался дважды, в настройках клавиатуры для клавиши 🌐 выберите «Ничего не делать».",
                             "Открыть клавиатуру", "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")
                    }
                }
                Panel(title: "Сторож") {
                    toggle("Предупреждать о проблемных процессах", Binding(get: { store.guardOn }, set: { store.guardOn = $0 }))
                    Text("Молчит, пока всё нормально. Предупредит, если процесс долго занимает целое ядро или его память час только растёт.").font(look.font(12)).dim()
                    HStack {
                        Text("Ядро занято дольше").font(look.font(12.5))
                        Segments(label: "Ядро занято дольше", options: [(5, "5 мин"), (10, "10 мин"), (30, "30 мин")], value: Binding(get: { store.busyMinutes }, set: { store.busyMinutes = $0 }))
                    }
                    if !store.muted.isEmpty {
                        HStack {
                            Text("Не слежу за: " + store.muted.sorted().joined(separator: ", ")).font(look.font(12)).dim().lineLimit(2)
                            ActionButton(title: "Следить снова", small: true) { store.muted = [] }
                        }
                    }
                }
                if !store.ignored.isEmpty {
                    Panel(title: "О чём не напоминать") {
                        ForEach(store.ignored.sorted(), id: \.self) { key in
                            HStack {
                                Text(quiet(key)).font(look.font(12.5)).lineLimit(1)
                                Spacer()
                                ActionButton(title: "Напоминать снова", small: true) { store.ignored.remove(key) }
                            }
                        }
                    }
                }
                Panel(title: "Работа") {
                    HStack {
                        Text("Обновлять окно каждые").font(look.font(12.5))
                        Segments(label: "Обновлять окно каждые", options: [(1.0, "1 с"), (2.0, "2 с"), (5.0, "5 с")], value: Binding(get: { store.interval }, set: { store.interval = $0 }))
                    }
                    toggle("Кабан в строке меню", Binding(get: { store.menuBar }, set: { store.menuBar = $0 }))
                    if store.menuBar {
                        toggle("Память рядом с кабаном", Binding(get: { store.menuMemory }, set: { store.menuMemory = $0 }))
                        toggle("Скорость сети рядом с кабаном", Binding(get: { store.menuNetwork }, set: { store.menuNetwork = $0 }))
                    }
                    toggle("Запускать при входе в систему", Binding(get: { atLogin }, set: { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch { store.say("Не получилось: \(error.localizedDescription)") }
                        atLogin = SMAppService.mainApp.status == .enabled
                    }))
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            fnAllowed = FnSwitcher.allowed
            fnDouble = FnSwitcher.systemReacts
            store.applyFn()
        }
    }

    private func quiet(_ key: String) -> String {
        let parts = key.split(separator: ":", maxSplits: 1).map(String.init)
        let what = ["hog": "нагрузка", "awake": "не даёт уснуть", "left": "забыто"][parts[0]] ?? ""
        return (parts.last ?? "").split(separator: "|").joined(separator: ", ") + " (\(what))"
    }

    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) { Text(title).font(look.font(12.5)) }.toggleStyle(.checkbox)
    }

    private func note(_ text: String, _ button: String, _ url: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(text).font(look.font(12)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            ActionButton(title: button, small: true) { NSWorkspace.shared.open(URL(string: url)!) }
        }
    }
}
