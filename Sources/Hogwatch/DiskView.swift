import HogCore
import SwiftUI

/// What work has left on the disk and what can go without loss.
struct DiskView: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        let chosen = store.chosenJunk
        VStack(spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "internaldrive").font(.system(size: 26))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.ui(18, .bold))
                    Text(store.junkStep.map { $0 + "…" } ?? (store.junk == nil ? "Поищу кэши Xcode, npm и Gradle, старые симуляторы, библиотеки в проектах и образы Docker. Сам ничего не удаляю." : "Отметьте лишнее. Перед удалением переспрошу."))
                        .font(.ui(12)).dim().fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if store.junkStep != nil { ProgressView().controlSize(.small) }
                if store.junk == nil { ActionButton(title: "Найти лишнее") { store.lookForJunk() } }
                else {
                    ActionButton(title: "Искать заново") { store.lookForJunk() }.disabled(store.junkStep != nil)
                    ActionButton(title: chosen.isEmpty ? "Убрать" : "Убрать \(size(chosen.reduce(0) { $0 + $1.bytes }))", danger: true) { store.removeJunk() }
                        .disabled(chosen.isEmpty || store.junkStep != nil)
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading).surface()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(store.junk ?? []) { section($0) }
                    if store.junk?.isEmpty == true, store.junkStep == nil { Text("Лишнего не нашлось: всё меньше 50 МБ.").font(.ui(12.5)).dim().padding(30) }
                }
                .padding(.bottom, 14)
            }
        }
        .padding(.horizontal, 14)
        .onAppear { if UserDefaults.standard.bool(forKey: "junkNow") { store.lookForJunk() } }
    }

    private var title: String {
        let free = store.snapshot.system.volumes.first { $0.path == "/" }.map { "Свободно \(size($0.available)) из \(size($0.total))" } ?? "Диск"
        guard let junk = store.junk, !junk.isEmpty else { return free }
        return "\(free), можно убрать до \(size(junk.reduce(0) { $0 + $1.bytes }))"
    }

    private func size(_ v: Int64) -> String { Format.bytes(Double(v), base: 1000) }

    private func section(_ s: JunkSection) -> some View {
        let free = s.items.filter { $0.busy == nil }.map(\.id)
        let all = !free.isEmpty && store.junkChosen.isSuperset(of: free)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(s.title).font(.ui(13.5, .semibold))
                Text(size(s.bytes)).font(.ui(12.5)).dim()
                Spacer()
                ActionButton(title: all ? "Снять отметки" : "Отметить все", small: true) {
                    if all { store.junkChosen.subtract(free) } else { store.junkChosen.formUnion(free) }
                }
                .disabled(free.isEmpty)
            }
            Text(s.note).font(.ui(11)).dim().fixedSize(horizontal: false, vertical: true)
            ForEach(s.items) { row($0) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).surface()
    }

    private func row(_ j: Junk) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { j.busy == nil && store.junkChosen.contains(j.id) }, set: { on in
                if on { store.junkChosen.insert(j.id) } else { store.junkChosen.remove(j.id) }
            })) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(j.title).font(.ui(12.5, .medium)).lineLimit(1)
                    Text(about(j)).font(.ui(10.5)).dim().lineLimit(1).truncationMode(.middle)
                }
                .padding(.leading, 4)
            }
            .toggleStyle(.checkbox).disabled(j.busy != nil)
            Spacer()
            Text(size(j.bytes)).font(.ui(12.5))
            if j.kind == .folder {
                Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: j.id)]) } label: {
                    Image(systemName: "folder").dim().frame(width: 22, height: 22).contentShape(.rect)
                }
                .buttonStyle(.plain).help("Показать в Finder").accessibilityLabel("Показать в Finder")
            } else { Color.clear.frame(width: 22, height: 22) }
        }
    }

    private func about(_ j: Junk) -> String {
        var parts = [j.busy, j.detail.isEmpty ? nil : j.detail].compactMap { $0 }
        if let used = j.used {
            let days = Int(Date().timeIntervalSince(used) / 86400)
            parts.append(days < 1 ? "трогали сегодня" : (days < 60 ? "не трогали \(days) дн." : "не трогали \(days / 30) мес."))
        }
        return parts.joined(separator: ", ")
    }
}
