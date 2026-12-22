import HogCore
import SwiftUI

/// Last minutes of one value, drawn the way of the look.
struct Chart: View {
    @Environment(\.look) private var look
    let values: [Double]
    let color: Color
    /// Fixed top of the scale; otherwise the largest value.
    var top: Double?
    /// The chart lies on a highlighted card, where the accent is the background.
    var active = false

    var body: some View {
        Canvas { context, size in
            guard !values.isEmpty else { return }
            let peak = max(top ?? 0, values.max() ?? 0, 0.0001)
            switch look.id {
            case .cargo, .orbit: columns(context, size, peak)
            case .dots: dots(context, size, peak)
            default: line(context, size, peak)
            }
        }
        .accessibilityHidden(true)
    }

    private func line(_ context: GraphicsContext, _ size: CGSize, _ peak: Double) {
        guard values.count > 1 else { return }
        let step = size.width / 59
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

    /// Solid columns, the highest one stands out.
    private func columns(_ context: GraphicsContext, _ size: CGSize, _ peak: Double) {
        let count = 30
        let shown = Array(values.suffix(count))
        let step = size.width / CGFloat(count)
        let highest = shown.max() ?? 0
        let ink = look.id == .cargo ? (active ? look.accent.ui : look.line.ui) : look.onPanel.main.ui
        let hot = look.id == .cargo ? ink : (active ? Color.white : look.accent.ui)
        context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(ink))
        for (i, v) in shown.enumerated() {
            let h = max(1, (size.height - 1) * v / peak)
            let x = size.width - CGFloat(shown.count - i) * step
            let isPeak = v == highest && v > 0
            let r = CGRect(x: x, y: size.height - 1 - h, width: max(1, step - (look.id == .cargo ? 0 : 1.5)), height: h)
            context.fill(Path(r), with: .color(isPeak ? hot : ink.opacity(look.id == .cargo ? 0.55 + 0.45 * v / peak : 1)))
        }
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

/// Half-circle scale of thin strokes.
struct Gauge: View {
    @Environment(\.look) private var look
    let share: Double
    let color: Color

    var body: some View {
        Canvas { context, size in
            let r = min(size.width / 2, size.height) - 1
            let centre = CGPoint(x: size.width / 2, y: size.height)
            let count = 40
            for i in 0...count {
                let part = Double(i) / Double(count)
                let a = Double.pi * (1 - part)
                var p = Path()
                p.move(to: CGPoint(x: centre.x + cos(a) * r * 0.74, y: centre.y - sin(a) * r * 0.74))
                p.addLine(to: CGPoint(x: centre.x + cos(a) * r, y: centre.y - sin(a) * r))
                context.stroke(p, with: .color(part <= share && share > 0 ? color : .white.opacity(0.16)), lineWidth: 2.4)
            }
        }
        .accessibilityHidden(true)
    }
}

struct CardData {
    let metric: Metric
    let value: String
    let detail: String
    let values: [Double]
    var top: Double?
    let active: Bool
    let index: Int

    /// "1,5 ГБ" is a number and a unit.
    var number: String { value.hasSuffix("%") ? String(value.dropLast()) : String(value.split(separator: " ").first ?? "") }
    var unit: String { value.hasSuffix("%") ? "%" : value.split(separator: " ").dropFirst().joined(separator: " ") }
    var share: Double {
        let peak = max(top ?? 0, values.max() ?? 0)
        return peak > 0 ? min(1, (values.last ?? 0) / peak) : 0
    }
}

/// One resource of the machine. A click sorts the table by it.
struct MetricCard: View {
    @Environment(\.look) private var look
    let data: CardData
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            face.padding(look.id == .cargo ? 12 : 11)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .surface(active: data.active)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("Сортировать по: \(data.metric.title.lowercased())")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(data.metric.title): \(data.value), \(data.detail)")
        .accessibilityAddTraits(data.active ? [.isButton, .isSelected] : .isButton)
    }

    private var chart: some View {
        Chart(values: data.values, color: look.bar(data.metric).ui, top: data.top, active: data.active)
    }

    private var detail: some View {
        Text(data.detail).font(look.font(10.5)).dim().monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
    }

    private func big(_ size: CGFloat, _ weight: Font.Weight, unit: CGFloat, width: Font.Width = .standard) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(data.number).font(.system(size: size, weight: weight).width(width)).monospacedDigit().tracking(weight == .bold ? -size * 0.03 : 0)
            Text(data.unit).font(.system(size: unit, weight: weight == .light ? .regular : weight))
        }
        .lineLimit(1).minimumScaleFactor(0.6)
    }

    @ViewBuilder private var face: some View {
        switch look.id {
        case .system:
            VStack(alignment: .leading, spacing: 2) {
                Text(data.metric.title).font(.caption).dim()
                big(20, .semibold, unit: 14)
                detail
                chart.frame(height: 26)
            }
        case .cargo:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(data.metric.title).font(look.font(11, .bold))
                    Spacer()
                    Text("0\(data.index)").font(look.font(10, .medium)).monospacedDigit()
                }
                Rectangle().fill(.primary).frame(height: 1)
                big(34, .bold, unit: 14)
                detail
                Spacer(minLength: 0)
                chart.frame(height: 26)
            }
        case .orbit:
            VStack(alignment: .leading, spacing: 4) {
                big(30, .bold, unit: 15)
                chart.frame(height: 38)
                Rectangle().fill(.primary).frame(height: 1.5)
                HStack {
                    Text(data.metric.title).font(look.font(11, .bold))
                    Spacer(minLength: 4)
                    detail
                }
            }
        case .paper:
            VStack(alignment: .leading, spacing: 6) {
                Text(data.metric.title).font(look.font(11, .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(data.active ? look.accent.ui : Color.black.opacity(0.06))
                    .foregroundStyle(data.active ? look.onAccent.ui : look.onPanel.main.ui)
                big(24, .medium, unit: 14)
                detail
                Spacer(minLength: 0)
                Track(share: data.share)
            }
        case .dots:
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("0\(data.index)").dim()
                    Text(data.metric.title.uppercased())
                    Spacer()
                    if data.active { Circle().fill(look.accent.ui).frame(width: 6, height: 6) }
                }
                .font(look.font(10.5, .medium)).lineLimit(1)
                HStack(alignment: .bottom, spacing: 7) {
                    if DotNumber.canDraw(data.number) { DotNumber(text: data.number, color: look.onPanel.main.ui, pitch: 3.6) }
                    else { Text(data.number).font(look.font(20)) }
                    Text(data.unit).font(look.font(12)).dim()
                }
                detail
                Spacer(minLength: 0)
                chart.frame(height: 33)
            }
        case .console:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(data.metric.title).font(look.font(12, .medium))
                    Spacer()
                    if data.top != nil { status }
                }
                if data.top != nil {
                    ZStack(alignment: .bottom) {
                        Gauge(share: data.share, color: level.color)
                        big(24, .light, unit: 12, width: .condensed).padding(.horizontal, 34)
                    }
                    .frame(height: 62)
                    .frame(maxWidth: .infinity)
                } else {
                    big(24, .light, unit: 12, width: .condensed)
                    chart.frame(height: 30)
                }
                Spacer(minLength: 0)
                detail
            }
        }
    }

    private var level: (title: String, color: Color) {
        if data.share > 0.9 { return ("предел", hex(0xE8636B)) }
        if data.share > 0.7 { return ("много", hex(0xE9A94B)) }
        return ("норма", hex(0x4CC38A))
    }

    private func hex(_ v: UInt32) -> Color {
        Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }

    private var status: some View {
        HStack(spacing: 4) {
            Circle().fill(level.color).frame(width: 6, height: 6)
            Text(level.title).font(look.font(10, .medium))
        }
        .padding(.horizontal, 7).padding(.vertical, 2)
        .background(level.color.opacity(0.18), in: .capsule)
    }
}

/// Groove pressed into paper with a copper strip inside.
struct Track: View {
    @Environment(\.look) private var look
    let share: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black.opacity(0.09).shadow(.inner(color: .black.opacity(0.3), radius: 2, x: 1, y: 1)))
                RoundedRectangle(cornerRadius: 2)
                    .fill(LinearGradient(colors: [Color(red: 0.80, green: 0.50, blue: 0.34), look.accent.ui], startPoint: .top, endPoint: .bottom))
                    .frame(width: max(4, (g.size.width - 4) * share)).padding(2)
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

struct Cards: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look

    var body: some View {
        let s = store.snapshot.system
        VStack(spacing: 12) {
            if look.id == .orbit { headline }
            HStack(spacing: look.id == .cargo ? 8 : 10) {
                if look.id == .cargo { leaderCard }
                card(1, .cpu, Format.percent(s.cpu, digits: 0), "ядер: \(s.cores.count)" + (s.cpuTemp.map { ", \(Format.celsius($0))" } ?? ""), top: 100)
                card(2, .memory, Format.bytes(Double(s.memory.used)), "из \(Format.bytes(Double(s.memory.total)))", top: 100)
                card(3, .gpu, s.gpu.map { Format.percent($0, digits: 0) } ?? "–", s.gpuMemory.map { "память \(Format.bytes(Double($0)))" } ?? " ", top: 100)
                card(4, .disk, Format.rate(s.diskRead + s.diskWrite), "↓ \(Format.rate(s.diskRead))  ↑ \(Format.rate(s.diskWrite))")
                card(5, .network, Format.rate(s.netIn + s.netOut), "↓ \(Format.rate(s.netIn))  ↑ \(Format.rate(s.netOut))")
            }
            .frame(height: height)
        }
    }

    private var height: CGFloat {
        switch look.id {
        case .system: 106
        case .cargo: 148
        case .orbit: 122
        case .paper: 118
        case .dots: 142
        case .console: 128
        }
    }

    private func card(_ i: Int, _ m: Metric, _ value: String, _ detail: String, top: Double? = nil) -> some View {
        MetricCard(data: CardData(metric: m, value: value, detail: detail, values: store.series[m] ?? [], top: top, active: store.sort == m, index: i)) { store.setSort(m) }
    }

    /// Who uses most of what the table is sorted by.
    private var measure: Metric { [.cpu, .memory, .gpu, .disk, .network, .watts].contains(store.sort) ? store.sort : .cpu }
    private var leader: Row? { store.top(measure, 1).first }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 8) {
            Rectangle().fill(look.line.ui).frame(height: 3)
            HStack(alignment: .lastTextBaseline, spacing: 16) {
                Text(leader?.name ?? " ").font(.system(size: 42, weight: .bold)).tracking(-1.4).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                if let leader {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("Больше всех: \(measure.title.lowercased())").font(look.font(11, .medium)).dim()
                        Text(measure.text(leader)).font(.system(size: 22, weight: .bold)).foregroundStyle(look.accent.ui).monospacedDigit()
                    }
                }
            }
        }
    }

    private var leaderCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Больше всех: \(measure.title.lowercased())").font(look.font(11, .bold)).lineLimit(1)
            Rectangle().fill(.primary).frame(height: 1)
            Text(leader?.name ?? " ").font(.system(size: 30, weight: .bold)).tracking(-1).lineLimit(2).minimumScaleFactor(0.55)
            Spacer(minLength: 0)
            Text(leader.map(measure.text) ?? " ").font(look.font(15, .bold)).monospacedDigit()
        }
        .padding(12)
        .frame(minWidth: 190, maxWidth: 260, maxHeight: .infinity, alignment: .topLeading)
        .surface()
        .accessibilityElement(children: .combine)
    }
}
