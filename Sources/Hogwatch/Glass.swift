import AppKit
import SwiftUI

/// The look "Стекло": dense frosted glass in graphite, thin light edges and no colour but the warnings.
/// The blur is the system's own, made outside the app, so it adds neither memory nor work here.
struct Frost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView { Self.view() }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}

    static func view() -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }
}

/// Graphite over the blur: dense enough for the text to be read over any desktop.
struct Graphite: View {
    var body: some View {
        LinearGradient(colors: [rgb(0x5B636C), rgb(0x434A53), rgb(0x363C45)], startPoint: .top, endPoint: .bottom).opacity(0.72)
    }
}

private func rgb(_ v: UInt32) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }

/// One piece of glass: a sheet that holds things, or a control pressed out of it.
struct GlassPiece: ViewModifier {
    enum Kind { case sheet, control, chosen, danger }
    var radius: CGFloat = 20
    var kind = Kind.sheet

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if kind == .sheet {
            // Plain colours are drawn by the system from a few numbers; a gradient the size of the table is a picture of megabytes.
            content.background(.white.opacity(0.06), in: shape).overlay(shape.strokeBorder(.white.opacity(0.15), lineWidth: 1).allowsHitTesting(false))
        } else {
            content
                .background(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom), in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: edge, startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false))
        }
    }

    private var fill: [Color] {
        switch kind {
        case .sheet: []
        case .control: [.black.opacity(0.1), .white.opacity(0.09)]
        case .chosen: [.white.opacity(0.16), .white.opacity(0.26)]
        case .danger: [rgb(0xA8474B).opacity(0.75), rgb(0xBF5A5C).opacity(0.85)]
        }
    }

    /// Light comes from above, and a pressed control catches it on the lower edge.
    private var edge: [Color] {
        switch kind {
        case .sheet: []
        case .control: [.black.opacity(0.25), .white.opacity(0.12), .white.opacity(0.42)]
        case .chosen: [.white.opacity(0.18), .white.opacity(0.2), .white.opacity(0.6)]
        case .danger: [.black.opacity(0.2), .white.opacity(0.1), .white.opacity(0.4)]
        }
    }
}

private extension View {
    func onSize(_ action: @escaping (CGSize) -> Void) -> some View {
        background(GeometryReader { g in
            Color.clear.onAppear { action(g.size) }.onChange(of: g.size) { _, new in action(new) }
        })
    }
}

/// The panel of the menu bar in the look "Стекло". A popover of the system brings its own back and arrow,
/// so this is a window of its own, all of one sheet of glass.
@MainActor
final class GlassPanel: NSPanel, NSWindowDelegate {
    private var top = NSPoint.zero
    private var onClose: (() -> Void)?

    override var canBecomeKey: Bool { true }

    init(_ view: some View, under anchor: NSRect, on screen: NSScreen?, onClose: @escaping () -> Void) {
        self.onClose = onClose
        super.init(contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.transient, .fullScreenAuxiliary, .moveToActiveSpace]
        // The size goes one way, from the contents to the window, and after the layout: both ways at once could loop.
        let host = NSHostingView(rootView: view.fixedSize().onSize { [weak self] in self?.fit($0) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        let size = host.fittingSize
        host.sizingOptions = []
        contentView = Self.glass(host)
        delegate = self
        let area = (screen ?? .main)?.visibleFrame ?? .zero
        top = NSPoint(x: min(max(anchor.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8), y: anchor.minY - 6)
        setContentSize(size)
        setFrameTopLeftPoint(top)
    }

    private static func glass(_ host: NSView) -> NSView {
        let v = Frost.view(), r: CGFloat = 22
        // The blur is made outside the app, so rounding the layer does not cut it, a mask does.
        let mask = NSImage(size: NSSize(width: r * 2 + 1, height: r * 2 + 1), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        v.maskImage = mask
        v.wantsLayer = true
        v.layer?.cornerRadius = r
        v.layer?.masksToBounds = true
        v.layer?.borderWidth = 1
        v.layer?.borderColor = NSColor.white.withAlphaComponent(0.2).cgColor
        host.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(host)
        NSLayoutConstraint.activate([host.topAnchor.constraint(equalTo: v.topAnchor), host.bottomAnchor.constraint(equalTo: v.bottomAnchor),
                                     host.leadingAnchor.constraint(equalTo: v.leadingAnchor), host.trailingAnchor.constraint(equalTo: v.trailingAnchor)])
        return v
    }

    /// Grows downwards when the contents change.
    private func fit(_ size: CGSize) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.onClose != nil, size.height > 1, abs(self.frame.height - size.height) > 0.5 || abs(self.frame.width - size.width) > 0.5 else { return }
            self.setFrame(NSRect(x: self.top.x, y: self.top.y - size.height, width: size.width, height: size.height), display: true)
            self.invalidateShadow()
        }
    }

    func windowDidResignKey(_ note: Notification) { close() }

    override func cancelOperation(_ sender: Any?) { close() }

    override func close() {
        guard let done = onClose else { return }
        onClose = nil
        super.close()
        // After the closing itself: the contents are thrown away together with their memory.
        DispatchQueue.main.async {
            self.contentView = nil
            done()
        }
    }
}
