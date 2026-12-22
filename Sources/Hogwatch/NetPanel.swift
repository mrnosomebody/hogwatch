import HogCore
import SwiftUI

/// The network in the panel of the menu bar: speeds, how they went, who uses it and the connection.
struct NetPanel: View {
    @ObservedObject var store: Store
    @Environment(\.look) private var look
    @AppStorage("netSpan") private var span = NetLog.Span.five
    @State private var link: Connection?
    @State private var asked = false

    var body: some View {
        let s = store.snapshot.system, points = store.net.points(span), apps = store.top(.network, 5).filter { $0.network > 0 }
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    speed("Скачивание", s.netIn, down: true)
                    speed("Отдача", s.netOut, down: false)
                }
                Segments(label: "За какое время", options: [(NetLog.Span.minute, "1 мин"), (.five, "5 мин"), (.quarter, "15 мин"), (.hour, "час"), (.day, "сутки")], value: $span)
                    .frame(maxWidth: .infinity)
                NetChart(points: points, span: span, down: look.down.ui, up: look.up.ui, grid: look.onPanel.main.ui.opacity(0.12)).frame(height: 84)
                HStack(spacing: 10) {
                    small("Самое быстрое ↓", Format.shortRate(points.map(\.down).max() ?? 0))
                    small("Самое быстрое ↑", Format.shortRate(points.map(\.up).max() ?? 0))
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 8) {
                Text("Кто пользуется сетью").font(.ui(11, .semibold)).dim()
                if apps.isEmpty { Text("Сейчас никто").font(.ui(12)).dim() }
                ForEach(apps) { row in
                    HStack(spacing: 8) {
                        Image(nsImage: Icons.icon(row.main)).resizable().scaledToFit().frame(width: 18, height: 18)
                        Text(row.name).font(.ui(12.5, .medium)).lineLimit(1).help(store.about(row))
                        Spacer(minLength: 4)
                        rate("↓", row.procs.reduce(0) { $0 + $1.netIn }, look.down)
                        rate("↑", row.procs.reduce(0) { $0 + $1.netOut }, look.up)
                    }
                }
            }
            .card()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    small("Скачано", Format.bytes(store.net.received))
                    small("Отдано", Format.bytes(store.net.sent))
                }
                if let since = store.net.since {
                    Text("С запуска Hogwatch, \(Format.duration(Date().timeIntervalSince(since)))").font(.ui(10.5)).dim()
                }
            }
            .card()
            HStack(spacing: 8) {
                Image(systemName: link == nil ? "wifi.slash" : (link?.title == "Wi-Fi" ? "wifi" : "network")).frame(width: 18)
                Text(link.map { "\($0.title), \($0.interface)" } ?? (asked ? "Нет подключения" : "Смотрю подключение")).font(.ui(12.5, .medium))
                Spacer()
                if let a = link?.address { Text(a).font(.ui(12)).dim().textSelection(.enabled).lineLimit(1).help("Адрес этого Mac в локальной сети") }
            }
            .card()
        }
        .task {
            // Asked while the panel is open and only then.
            while !Task.isCancelled {
                link = await Task.detached { Connection.current() }.value
                asked = true
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func speed(_ title: String, _ value: Double, down: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: down ? "arrow.down" : "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle((down ? look.down : look.up).ui)
                .frame(width: 30, height: 30).background((down ? look.down : look.up).ui.opacity(0.18), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.ui(10.5)).dim()
                Text(Format.shortRate(value)).font(.digits(19)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func small(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.ui(10.5)).dim()
            Text(value).font(.digits(15))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rate(_ arrow: String, _ value: Double, _ color: NSColor) -> some View {
        HStack(spacing: 3) {
            Text(arrow).foregroundStyle(color.ui)
            Text(Format.shortRate(value))
        }
        .font(.ui(11)).lineLimit(1).frame(width: 78, alignment: .trailing)
    }
}

private extension View {
    func card() -> some View { padding(12).frame(maxWidth: .infinity, alignment: .leading).surface() }
}

/// Two lines over real time: a sleep of the Mac or a restart is a gap.
struct NetChart: View {
    let points: [NetLog.Point]
    let span: NetLog.Span
    let down, up, grid: Color

    var body: some View {
        Canvas { context, size in
            for n in 1...3 {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height * CGFloat(n) / 4))
                line.addLine(to: CGPoint(x: size.width, y: size.height * CGFloat(n) / 4))
                context.stroke(line, with: .color(grid), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            let peak = max(points.map { max($0.down, $0.up) }.max() ?? 0, 1024)
            let now = Date(), whole = Double(span.rawValue), gap = max(15, whole / 120 * 2.5, span == .day ? 150 : 0)
            func draw(_ value: KeyPath<NetLog.Point, Double>, _ color: Color) {
                var line = Path(), last: NetLog.Point?
                for p in points {
                    let at = CGPoint(x: size.width * (1 - now.timeIntervalSince(p.at) / whole), y: size.height - 1 - (size.height - 3) * p[keyPath: value] / peak)
                    if let l = last, p.at.timeIntervalSince(l.at) <= gap { line.addLine(to: at) } else { line.move(to: at) }
                    last = p
                }
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            draw(\.up, up)
            draw(\.down, down)
        }
        .accessibilityLabel("График скорости сети")
    }
}
