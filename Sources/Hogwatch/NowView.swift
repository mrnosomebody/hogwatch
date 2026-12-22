import HogCore
import SwiftUI

/// The first screen: not numbers but an answer, what is wrong and what to press.
struct NowView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    @AppStorage("historyHours") private var hours = 1

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                summary
                ForEach(store.findings) { FindingCard(store: store, finding: $0) }
                if let t = store.totals, !t.programs.isEmpty { day(t) }
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
        }
    }

    private var summary: some View {
        let s = store.snapshot.system
        let calm = store.findings.isEmpty
        return HStack(spacing: 14) {
            Image(systemName: !store.lookedAround ? "magnifyingglass" : (calm ? "checkmark.circle.fill" : "exclamationmark.circle.fill")).font(.system(size: 30))
            VStack(alignment: .leading, spacing: 3) {
                Text(!store.lookedAround && calm ? "Осматриваюсь" : (calm ? "Всё спокойно" : "Стоит посмотреть: \(store.findings.count)")).font(look.font(20, .bold))
                Text("Процессор занят на \(Format.percent(s.cpu, digits: 0)), память на \(Format.percent(s.memory.usedShare * 100, digits: 0))"
                    + (s.cpuTemp.map { ", нагрев \(Format.celsius($0))" } ?? ""))
                    .font(look.font(12.5)).dim().monospacedDigit()
            }
            Spacer()
            ActionButton(title: "Все процессы") { store.tab = .processes }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
    }

    private func day(_ t: BlackBox.Totals) -> some View {
        let today = Calendar.current.isDateInToday(t.since)
        let since = t.since.formatted(date: today ? .omitted : .abbreviated, time: .shortened)
        return Panel(title: "Кто занимал процессор, начиная с \(since)") {
            ForEach(t.programs, id: \.name) { p in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.ui(12.5, .medium)).lineLimit(1)
                        if let what = store.rows.first(where: { $0.name == p.name }).map(store.about) ?? Explain.about(p.name) { Text(what).font(.ui(10.5)).dim().lineLimit(1) }
                    }
                    .frame(width: 260, alignment: .leading)
                    GeometryReader { g in tone.frame(width: max(2, g.size.width * p.seconds / max(t.programs[0].seconds, 1))) }.frame(height: 6)
                    Text(Format.duration(p.seconds)).dim().monospacedDigit().frame(width: 100, alignment: .trailing)
                }
                .font(look.font(12.5))
            }
            HStack {
                Text("Время работы одного ядра").font(look.font(11)).dim()
                Spacer()
                ActionButton(title: "Когда было тяжелее всего", small: true) {
                    hours = 24
                    store.tab = .history
                }
            }
        }
    }

    private var tone: Color { look.bar(.cpu).ui }
}

private struct FindingCard: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    let finding: Finding

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: finding.kind.symbol).font(.system(size: 17)).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(finding.title).font(look.font(14, .semibold))
                    Text(finding.detail).font(look.font(12.5)).dim().fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                buttons
            }
            if finding.kind == .memory { ForEach(finding.rows) { program($0) } }
            ForEach(finding.leftovers) { leftover($0) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
    }

    @ViewBuilder private var buttons: some View {
        switch finding.kind {
        case .hog, .awake:
            if let row = finding.rows.first {
                if finding.kind == .hog, !row.main.tamed, !row.main.stopped {
                    ActionButton(title: "Усмирить", small: true) { store.tame([row], true) }
                        .help("Перевести на экономные ядра: программа работает, но не мешает")
                }
                ActionButton(title: "Завершить", small: true) { store.stop([row], force: false) }
            }
            mute(finding.id)
        case .leftovers:
            if store.cleaning { ProgressView().controlSize(.small) }
            else if finding.leftovers.count > 1 { ActionButton(title: "Убрать все", small: true) { store.clean(finding.leftovers) } }
        case .disk:
            ActionButton(title: "Что занимает место", small: true) {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.Storage")!)
            }
        case .memory, .heat: EmptyView()
        }
    }

    private func mute(_ key: String) -> some View {
        Button { store.ignore(key) } label: { Image(systemName: "bell.slash").dim().frame(width: 22, height: 22).contentShape(.rect) }
            .buttonStyle(.plain)
            .help("Это нормально, больше не напоминать")
            .accessibilityLabel("Больше не напоминать")
    }

    private func program(_ row: Row) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: Icons.icon(row.main)).resizable().scaledToFit().frame(width: 20, height: 20)
            Text(row.name).lineLimit(1)
            Spacer()
            Text(Format.bytes(Double(row.memory))).dim().monospacedDigit()
            ActionButton(title: "Завершить", small: true) { store.stop([row], force: false) }
        }
        .font(look.font(12.5)).padding(.leading, 36)
    }

    private func leftover(_ l: Leftover) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(l.name).font(look.font(12.5, .medium)).lineLimit(1)
                Text(about(l)).font(look.font(11.5)).dim().lineLimit(1).truncationMode(.middle)
            }
            .help(l.procs[0].path)
            Spacer()
            Text(Format.bytes(Double(l.memory))).font(look.font(12.5)).dim().monospacedDigit()
            ActionButton(title: "Убрать", small: true) { store.clean([l]) }.disabled(store.cleaning)
            mute(l.key)
        }
        .padding(.leading, 36)
    }

    private func about(_ l: Leftover) -> String {
        var parts = ["запущен \(Format.duration(l.age(Date()))) назад"]
        if !l.ports.isEmpty { parts.append((l.ports.count == 1 ? "порт " : "порты ") + l.ports.map(String.init).joined(separator: ", ")) }
        if l.kind == .orphan { parts.append("терминал, из которого запускали, закрыт") }
        if !l.folder.isEmpty { parts.append((l.folder as NSString).abbreviatingWithTildeInPath) }
        return parts.joined(separator: ", ")
    }
}

extension Finding.Kind {
    var symbol: String {
        switch self {
        case .memory: "memorychip"
        case .heat: "thermometer.high"
        case .hog: "gauge.with.dots.needle.67percent"
        case .disk: "internaldrive"
        case .leftovers: "clock.arrow.circlepath"
        case .awake: "moon.zzz"
        }
    }
}
