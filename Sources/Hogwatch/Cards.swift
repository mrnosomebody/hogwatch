import HogCore
import SwiftUI

/// Last minutes of one value, drawn the way of the look.
struct Chart: View {
    @Environment(\.look) private var look
    let values: [Double]
    let color: Color
    /// Fixed top of the scale; otherwise the largest value.
    var top: Double?

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let peak = max(top ?? 0, values.max() ?? 0, 0.0001)
            switch look.id {
            case .dots: dots(context, size, peak)
            default: line(context, size, peak)
            }
        }
        .accessibilityHidden(true)
    }

    private func line(_ context: GraphicsContext, _ size: CGSize, _ peak: Double) {
        guard values.count > 1 else { return }
        // A young chart fills its place too, not a corner of it.
        let step = size.width / CGFloat(max(1, values.count - 1))
        var line = Path()
        for (i, v) in values.enumerated() {
            let p = CGPoint(x: size.width - CGFloat(values.count - 1 - i) * step, y: size.height - 1 - (size.height - 2) * v / peak)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: size.height))
        area.addLine(to: CGPoint(x: size.width - CGFloat(values.count - 1) * step, y: size.height))
        context.fill(area, with: .color(color.opacity(0.18)))
        context.stroke(line, with: .color(color), lineWidth: 1.5)
    }

    /// A panel of lamps.
    private func dots(_ context: GraphicsContext, _ size: CGSize, _ peak: Double) {
        let pitch: CGFloat = 5.5, d: CGFloat = 3.2
        let columns = Int(size.width / pitch), rows = max(1, Int(size.height / pitch))
        let shown = Array(values.suffix(columns))
        for c in 0..<columns {
            let i = c - (columns - shown.count)
            let lit = i >= 0 ? Int((shown[i] / peak * Double(rows)).rounded(.up)) : 0
            for r in 0..<rows {
                let rect = CGRect(x: CGFloat(c) * pitch, y: size.height - CGFloat(r + 1) * pitch, width: d, height: d)
                let on = r < lit
                let hot = on && i == shown.count - 1
                context.fill(Path(ellipseIn: rect), with: .color(hot ? look.accent.ui : .white.opacity(on ? 0.85 : 0.1)))
            }
        }
    }
}

/// Digits made of dots.
struct DotNumber: View {
    let text: String
    let color: Color
    var pitch: CGFloat = 4

    private static let glyphs: [Character: [String]] = [
        "0": ["01110", "10001", "10011", "10101", "11001", "10001", "01110"], "1": ["00100", "01100", "00100", "00100", "00100", "00100", "01110"],
        "2": ["01110", "10001", "00001", "00010", "00100", "01000", "11111"], "3": ["11111", "00010", "00100", "00010", "00001", "10001", "01110"],
        "4": ["00010", "00110", "01010", "10010", "11111", "00010", "00010"], "5": ["11111", "10000", "11110", "00001", "00001", "10001", "01110"],
        "6": ["00110", "01000", "10000", "11110", "10001", "10001", "01110"], "7": ["11111", "00001", "00010", "00100", "01000", "01000", "01000"],
        "8": ["01110", "10001", "10001", "01110", "10001", "10001", "01110"], "9": ["01110", "10001", "10001", "01111", "00001", "00010", "01100"],
        ",": ["00", "00", "00", "00", "01", "01", "10"],
    ]

    static func canDraw(_ text: String) -> Bool { !text.isEmpty && text.allSatisfy { glyphs[$0] != nil } }

    var body: some View {
        let shapes = text.compactMap { Self.glyphs[$0] }
        let columns = shapes.reduce(0) { $0 + $1[0].count + 1 } - 1
        Canvas { context, _ in
            var x = 0
            for glyph in shapes {
                for (r, line) in glyph.enumerated() {
                    for (c, bit) in line.enumerated() where bit == "1" {
                        let rect = CGRect(x: CGFloat(x + c) * pitch, y: CGFloat(r) * pitch, width: pitch * 0.8, height: pitch * 0.8)
                        context.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
                x += glyph[0].count + 1
            }
        }
        .frame(width: CGFloat(max(1, columns)) * pitch, height: 7 * pitch)
    }
}

struct CardData {
    let metric: Metric
    let value: String
    var detail = ""
    /// The detail is a warning.
    var alert = false
    let values: [Double]
    var top: Double?
    let active: Bool
    /// Who takes most of it and how much.
    var leader: (row: Row, text: String)?

    /// "1,5 ГБ" is a number and a unit.
    var number: String { value.hasSuffix("%") ? String(value.dropLast()) : String(value.split(separator: " ").first ?? "") }
    var unit: String { value.hasSuffix("%") ? "%" : value.split(separator: " ").dropFirst().joined(separator: " ") }
}

/// One resource of the machine: how much, how it went and who takes most. A click sorts the table by it.
struct MetricCard: View {
    @Environment(\.look) private var look
    let data: CardData
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(data.metric.title).font(.ui(11.5, .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(data.detail).font(.ui(10.5, data.alert ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75)
                        .foregroundStyle(data.alert ? (look.custom ? look.accent.ui : look.danger.ui) : look.onPanel.dim.ui)
                }
                Spacer(minLength: 6)
                HStack(alignment: .bottom, spacing: 10) {
                    amount.layoutPriority(1)
                    Chart(values: data.values, color: look.bar(data.metric).ui, top: data.top).frame(height: 32).frame(maxWidth: .infinity)
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if let l = data.leader {
                        Image(nsImage: Icons.icon(l.row.main)).resizable().scaledToFit().frame(width: 14, height: 14)
                        Text(l.row.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(l.text).dim().lineLimit(1).layoutPriority(1)
                    } else {
                        Text("никто не занимает").dim()
                    }
                }
                .font(.ui(10.5)).frame(height: 14)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .surface(active: data.active)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Сортировать по: \(data.metric.title.lowercased())")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(data.metric.title): \(data.value). \(data.detail). " + (data.leader.map { "Больше всех \($0.row.name), \($0.text)" } ?? ""))
        .accessibilityAddTraits(data.active ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var amount: some View {
        if data.metric == .network {
            // Two speeds, download above upload.
            VStack(alignment: .leading, spacing: 1) {
                ForEach(data.value.components(separatedBy: "\n"), id: \.self) { Text($0).font(.digits(15)).lineLimit(1) }
            }
            .fixedSize()
        } else {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                if look.id == .dots, DotNumber.canDraw(data.number) { DotNumber(text: data.number, color: look.onPanel.main.ui, pitch: 3.4) }
                else { Text(data.number).font(.digits(32)) }
                Text(data.unit).font(.ui(11.5, .medium)).dim()
            }
            .lineLimit(1).fixedSize()
        }
    }
}

struct Cards: View {
    @ObservedObject var store: Store

    var body: some View {
        let s = store.snapshot.system
        let hot = (s.cpuTemp ?? 0) >= 90, tight = s.memory.pressure >= 2
        let disk = s.volumes.first { $0.path == "/" }
        HStack(spacing: 10) {
            card(.cpu, Format.percent(s.cpu, digits: 0), s.cpuTemp.map(Format.celsius) ?? "ядер: \(s.cores.count)", alert: hot, top: 100)
            card(.memory, Format.bytes(Double(s.memory.used)), tight ? "не хватает" : "из \(Format.bytes(Double(s.memory.total), whole: true))", alert: tight, top: 100)
            card(.gpu, s.gpu.map { Format.percent($0, digits: 0) } ?? "–", s.gpuTemp.map(Format.celsius) ?? "", top: 100)
            card(.disk, Format.rate(s.diskRead + s.diskWrite), disk.map { "свободно \(Format.bytes(Double($0.available), base: 1000, whole: true))" } ?? "")
            card(.network, "↓ \(Format.shortRate(s.netIn))\n↑ \(Format.shortRate(s.netOut))", "")
        }
        .frame(height: 112)
    }

    private func card(_ m: Metric, _ value: String, _ detail: String, alert: Bool = false, top: Double? = nil) -> some View {
        // On the card the whole processor is 100%, so its leader is measured the same way.
        let leader = store.leaders[m].map { r in (row: r, text: m == .cpu ? Format.percent(r.cpu / Double(max(1, store.snapshot.system.cores.count)), digits: 0) : m.text(r)) }
        return MetricCard(data: CardData(metric: m, value: value, detail: detail, alert: alert, values: store.series[m] ?? [], top: top, active: store.sort == m, leader: leader)) { store.setSort(m) }
    }
}
