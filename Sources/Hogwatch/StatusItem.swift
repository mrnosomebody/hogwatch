import AppKit
import HogCore
import SwiftUI

/// The boar in the menu bar. macOS itself plays the frames, so running costs the app nothing;
/// when the Mac is quiet he sleeps and nothing moves at all.
@MainActor
final class StatusItem: NSObject, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let boar = CALayer()
    private let meter = CpuMeter()
    private let light = LightMeter()
    private var timer: Timer?
    private var popover: NSPopover?
    private var shown = ""
    private var written = ""
    private let store: Store

    init(_ store: Store) {
        self.store = store
        super.init()
        let button = item.button!
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggle)
        button.wantsLayer = true
        boar.contentsGravity = .resizeAspect
        button.layer?.addSublayer(boar)
        _ = meter.read()
        tick()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        // Lets macOS join the wake-up with others.
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // For pictures of the screens: "-panelNow net" opens the panel by itself.
        if let wanted = UserDefaults.standard.string(forKey: "panelNow") {
            Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    NSApp.activate(ignoringOtherApps: true)
                    self?.store.panelNet = wanted == "net"
                    self?.toggle()
                }
            }
        }
    }

    func remove() {
        timer?.invalidate()
        NSStatusBar.system.removeStatusItem(item)
    }

    private func tick() {
        guard let button = item.button else { return }
        let cpu = meter.read().total
        var columns = [("ЦП", Format.percent(cpu, digits: 0))]
        if store.menuMemory { columns.append(("ОЗУ", Format.percent(light.memory(), digits: 0))) }
        // Asked always, the panel shows the last day; the first answer has no speed yet.
        let read = light.network()
        if read.seconds > 0 { store.net.add(down: read.down, up: read.up, seconds: read.seconds) }
        let net = store.menuNetwork ? read : nil
        let speed = net.map { ("↓ " + Format.shortRate($0.down), "↑ " + Format.shortRate($0.up)) }
        let text = columns.map { "\($0.0) \($0.1)" }.joined(separator: ", ") + (speed.map { ", \($0.0), \($0.1)" } ?? "")
        if text != written {
            written = text
            button.image = Plate.image(columns, speed)
            button.setAccessibilityLabel("Hogwatch: " + text)
        }
        let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let hot = store.isHot
        let pace = cpu < 8 ? 0 : (cpu < 25 ? 1 : (cpu < 50 ? 2 : (cpu < 75 ? 3 : 4)))
        let state = "\(pace) \(hot) \(dark)"
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let plate = button.cell.flatMap { ($0 as? NSButtonCell)?.imageRect(forBounds: button.bounds) } ?? .zero
        let rect = NSRect(x: plate.minX, y: plate.midY - 8, width: 24, height: 16)
        if boar.frame != rect { boar.frame = rect }
        if state != shown {
            shown = state
            let scale = button.window?.backingScaleFactor ?? 2
            boar.contentsScale = scale
            boar.removeAllAnimations()
            let color = dark ? NSColor.white : NSColor.black
            if pace == 0 {
                boar.contents = Boar.frame(.sleeping, color, scale)
            } else {
                let frames = (0..<4).map { Boar.frame(.running(step: $0, hot: hot), color, scale) }
                boar.contents = frames[0]
                let run = CAKeyframeAnimation(keyPath: "contents")
                run.values = frames + [frames[0]]
                run.calculationMode = .discrete
                run.duration = [1, 1.2, 0.8, 0.52, 0.34][pace]
                run.repeatCount = .infinity
                run.isRemovedOnCompletion = false
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { boar.add(run, forKey: "run") }
            }
        }
        CATransaction.commit()
    }

    @objc private func toggle() {
        if let popover { return popover.close() }
        if let button = item.button, let event = NSApp.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown {
            let speeds = store.menuNetwork ? Plate.net + (button.bounds.width - (button.image?.size.width ?? 0)) / 2 : 0
            store.panelNet = speeds > 0 && button.convert(event.locationInWindow, from: nil).x > button.bounds.maxX - speeds
        }
        let p = NSPopover()
        p.behavior = .transient
        p.delegate = self
        p.contentViewController = NSHostingController(rootView: MenuPanel(store: store))
        popover = p
        store.popoverOpen = true
        p.show(relativeTo: item.button!.bounds, of: item.button!, preferredEdge: .minY)
        p.contentViewController?.view.window?.makeKey()
    }

    // The panel is thrown away: kept hidden it would hold memory and be redrawn.
    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
        popover = nil
        store.popoverOpen = false
    }

    func closePanel() { popover?.close() }
}

/// Numbers to the right of the boar: a small caption above each, two speeds of the network one above the other.
@MainActor
enum Plate {
    static let net: CGFloat = 56
    static func image(_ columns: [(String, String)], _ speed: (String, String)?) -> NSImage {
        // Widths are fixed, otherwise the neighbours in the menu bar would jump.
        let column: CGFloat = 29, start: CGFloat = 29
        let size = NSSize(width: start + column * CGFloat(columns.count) + (speed == nil ? 0 : net), height: 20)
        let image = NSImage(size: size, flipped: false) { _ in
            func draw(_ text: String, _ font: NSFont, _ alpha: CGFloat, right: CGFloat? = nil, x: CGFloat = 0, y: CGFloat) {
                let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black.withAlphaComponent(alpha)])
                s.draw(at: NSPoint(x: right.map { $0 - s.size().width } ?? x, y: y))
            }
            let digits = NSFont(name: "DINAlternate-Bold", size: 13) ?? .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            for (i, c) in columns.enumerated() {
                let x = start + column * CGFloat(i)
                draw(c.0, .ui(7, .semibold), 0.65, x: x, y: 11.5)
                draw(c.1, digits, 1, x: x, y: -1.5)
            }
            if let speed {
                draw(speed.0, .ui(8.5, .semibold), 1, right: size.width, y: 9.5)
                draw(speed.1, .ui(8.5, .semibold), 1, right: size.width, y: -0.5)
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// Drawn by code, 22 by 16 points.
enum Boar {
    enum Pose { case sleeping, running(step: Int, hot: Bool) }

    static func frame(_ pose: Pose, _ color: NSColor, _ scale: CGFloat) -> CGImage {
        let w = Int(24 * scale), h = Int(16 * scale)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.scaleBy(x: scale, y: scale)
        c.setFillColor(color.cgColor)
        c.setStrokeColor(color.cgColor)
        c.setLineCap(.round)
        func line(_ a: CGPoint, _ b: CGPoint, _ width: CGFloat) {
            c.setLineWidth(width)
            c.move(to: a)
            c.addLine(to: b)
            c.strokePath()
        }
        func triangle(_ a: CGPoint, _ b: CGPoint, _ d: CGPoint) {
            c.move(to: a)
            c.addLine(to: b)
            c.addLine(to: d)
            c.closePath()
            c.fillPath()
        }
        switch pose {
        case .sleeping:
            c.fillEllipse(in: CGRect(x: 2, y: 1, width: 14, height: 8))
            c.fillEllipse(in: CGRect(x: 12, y: 1, width: 7, height: 6))
            c.fill(CGRect(x: 17, y: 1.6, width: 3.4, height: 3))
            triangle(CGPoint(x: 13, y: 6), CGPoint(x: 16.5, y: 6.4), CGPoint(x: 13.6, y: 9.4))
            // Two "z" above the head.
            for (x, y, s) in [(18.0, 8.5, 2.4), (20.6, 12.0, 2.8)] {
                c.setLineWidth(1)
                c.move(to: CGPoint(x: x, y: y + s))
                c.addLine(to: CGPoint(x: x + s, y: y + s))
                c.addLine(to: CGPoint(x: x, y: y))
                c.addLine(to: CGPoint(x: x + s, y: y))
                c.strokePath()
            }
        case .running(let step, let hot):
            let up: CGFloat = step % 2 == 0 ? 0 : 0.9
            c.fillEllipse(in: CGRect(x: 3, y: 4.5 + up, width: 13.5, height: 7.6))
            c.fillEllipse(in: CGRect(x: 12, y: 4.5 + up, width: 7.4, height: 6.6))
            c.fill(CGRect(x: 17.5, y: 5 + up, width: 3.6, height: 3.2))
            triangle(CGPoint(x: 12.6, y: 9.8 + up), CGPoint(x: 16.4, y: 10.2 + up), CGPoint(x: 13.4, y: 14 + up))
            line(CGPoint(x: 3.4, y: 9 + up), CGPoint(x: 1.2, y: 11 + up), 1.1)
            // Legs swing: together, apart, together, crossed.
            let swing: [CGFloat] = [0, 2.6, 0, -2.6]
            let d = swing[step]
            for (x, s) in [(5.8, d), (8.0, -d), (12.2, d), (14.2, -d)] {
                line(CGPoint(x: x, y: 5.6 + up), CGPoint(x: x + s, y: 1.2 + (abs(s) > 1 ? 0.8 : 0)), 1.9)
            }
            if hot {
                c.setFillColor(NSColor.systemCyan.cgColor)
                c.fillEllipse(in: CGRect(x: 19.6 - CGFloat(step % 2), y: 11.6 - CGFloat(step) * 0.6, width: 2.4, height: 3.2))
            }
        }
        // The eye is a hole.
        c.setBlendMode(.clear)
        if case .running = pose { c.fillEllipse(in: CGRect(x: 15.6, y: 8 + (step(pose) % 2 == 0 ? 0 : 0.9), width: 1.4, height: 1.4)) }
        return c.makeImage()!
    }

    private static func step(_ pose: Pose) -> Int { if case .running(let s, _) = pose { s } else { 0 } }
}

struct MenuPanel: View {
    @ObservedObject var store: Store
    @State private var metric = Metric.cpu

    private var look: Look {
        var look = Look.named(store.lookID)
        look.onGlass = true
        return look
    }

    var body: some View {
        let look = look
        VStack(alignment: .leading, spacing: 10) {
            Segments(label: "Что показать", options: [(false, "Обзор"), (true, "Сеть")], value: $store.panelNet)
            if store.panelNet { NetPanel(store: store) } else { overview }
            Divider()
            footer
        }
        .font(.ui(12.5))
        .padding(12)
        .frame(width: 400)
        .ink(look.onWindow)
        .tint(look.custom ? look.accent.ui : nil)
        .environment(\.look, look)
        .background {
            // The system's panel is glass of its own, painted looks cover it together with the arrow.
            if look.dark == true { WindowBackground().environment(\.look, look).padding(-20) }
        }
    }

    private var overview: some View {
        let s = store.snapshot.system
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                stat("CPU", Format.percent(s.cpu, digits: 0))
                stat("Память", Format.percent(s.memory.usedShare * 100, digits: 0))
                stat("GPU", s.gpu.map { Format.percent($0, digits: 0) } ?? "–")
                if let t = s.cpuTemp { stat("Нагрев", Format.celsius(t)) }
            }
            HStack {
                stat("Скачивание", Format.shortRate(s.netIn))
                stat("Отдача", Format.shortRate(s.netOut))
                stat("Диск", Format.rate(s.diskRead + s.diskWrite))
            }
            if let first = store.findings.first {
                Button { store.openWindow() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: first.kind.symbol).foregroundStyle(.orange)
                        Text(first.title).fontWeight(.medium).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Text(store.findings.count > 1 ? "ещё \(store.findings.count - 1)" : "Подробнее").font(.ui(10.5)).dim()
                        Image(systemName: "chevron.right").font(.ui(10.5)).dim()
                    }
                    .padding(8).contentShape(.rect)
                    .background(.orange.opacity(0.12), in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            } else if store.lookedAround {
                Label("Всё спокойно", systemImage: "checkmark.circle").dim()
            }
            Segments(label: "Показать", options: [(Metric.cpu, "Процессор"), (.memory, "Память"), (.watts, "Энергия")], value: $metric)
            ForEach(store.top(metric, 6)) { row in
                HStack(spacing: 8) {
                    Image(nsImage: Icons.icon(row.main)).resizable().scaledToFit().frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.name).font(.ui(12.5, .medium)).lineLimit(1)
                        Text(store.about(row)).font(.ui(10)).dim().lineLimit(1)
                    }
                    Spacer()
                    Text(metric.text(row)).monospacedDigit().dim()
                    // The space stays, so that the numbers line up.
                    KillButton(name: row.name) { store.stop([row], force: true) }
                        .opacity(Killer.canFreeze(row.main) ? 1 : 0).disabled(!Killer.canFreeze(row.main))
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Открыть Hogwatch") { store.openWindow() }
            Spacer()
            if store.frozen.isEmpty {
                Button("Освободить Mac") { store.freeMac() }.disabled(store.freeList.isEmpty)
                    .help(store.freeList.isEmpty ? "Сначала выберите программы в разделе «Освободить»" : "Заморозить программы из вашего списка")
            } else {
                Button("Вернуть всё") { store.unfreeze(store.frozen) }
            }
            Button("Выйти") { NSApp.terminate(nil) }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.ui(10.5)).dim()
            Text(value).font(.digits(19)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
