import AppKit
import SwiftUI

/// The look "Стекло": clear pieces with a bright edge over a coloured backdrop, so that there is something to bend.
/// Nothing here moves by itself: a still picture costs nothing between updates.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack {
                LinearGradient(colors: dark ? [rgb(0x1B1838), rgb(0x0E1A33), rgb(0x0A2A33)] : [rgb(0xD9CDF3), rgb(0xE9DCE9), rgb(0xBFD9F5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                glow(dark ? 0x5B3DF0 : 0xA18BFF, dark ? 0.75 : 0.8, w * 0.75).position(x: w * 0.12, y: h * 0.1)
                glow(dark ? 0xD9467A : 0xFFB3A0, dark ? 0.5 : 0.85, w * 0.6).position(x: w * 0.82, y: h * 0.02)
                glow(dark ? 0x0FA3C7 : 0x74D3F2, dark ? 0.6 : 0.8, w * 0.8).position(x: w * 0.9, y: h * 0.85)
                glow(dark ? 0x2A55E5 : 0xF7A8D8, dark ? 0.6 : 0.6, w * 0.6).position(x: w * 0.25, y: h * 0.95)
                // Balls with an edge: the bend of the glass is seen on them.
                ball(dark ? 0x8A6CFF : 0x9E86FF, dark ? 0x3A1FB0 : 0xD7CBFF, h * 0.42).position(x: w * 0.3, y: h * 0.13)
                ball(dark ? 0x35C6E8 : 0x5CC4F0, dark ? 0x0B4F78 : 0xC9EEFF, h * 0.3).position(x: w * 0.71, y: h * 0.24)
                ball(dark ? 0xF07AA8 : 0xFF9FB6, dark ? 0x6E1F4E : 0xFFE0D6, h * 0.55).position(x: w * 0.97, y: h * 0.62)
                ball(dark ? 0x4F7BFF : 0x8FB2FF, dark ? 0x18287A : 0xDDE6FF, h * 0.5).position(x: w * 0.06, y: h * 0.75)
            }
            .drawingGroup()
        }
        .accessibilityHidden(true)
    }

    private func glow(_ color: UInt32, _ alpha: Double, _ size: CGFloat) -> some View {
        Circle().fill(RadialGradient(colors: [rgb(color).opacity(alpha), rgb(color).opacity(0)], center: .center, startRadius: 0, endRadius: size / 2)).frame(width: size, height: size)
    }

    private func ball(_ a: UInt32, _ b: UInt32, _ size: CGFloat) -> some View {
        Circle().fill(LinearGradient(colors: [rgb(b), rgb(a)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: size, height: size).opacity(0.75)
    }
}

private func rgb(_ v: UInt32) -> Color { Color(.sRGB, red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }

/// One piece of clear glass. On macOS 26 the system bends what is behind it; the light on the edge is ours in every version.
struct GlassPiece: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let radius: CGFloat
    var tint: Color?
    /// False on top of other glass: the light stays, the bending is left to the piece below.
    var bends = true
    var lifted = true

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), dark = scheme == .dark
        content
            .background {
                ZStack {
                    if let tint { shape.fill(LinearGradient(colors: [tint.opacity(0.75), tint], startPoint: .top, endPoint: .bottom)) }
                    // A thin veil keeps the text readable, brighter where the light falls.
                    shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.16 : 0.5), .white.opacity(dark ? 0.04 : 0.2), .white.opacity(dark ? 0.09 : 0.34)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .opacity(tint == nil ? 1 : 0.5)
                    // Thickness: light gathers inside the upper edge, shade inside the lower one.
                    shape.strokeBorder(.white.opacity(dark ? 0.35 : 0.9), lineWidth: 3).blur(radius: 2.5).offset(x: 1, y: 1.5).mask(shape)
                    shape.strokeBorder(.black.opacity(dark ? 0.4 : 0.12), lineWidth: 3).blur(radius: 3).offset(x: -1, y: -1.5).mask(shape)
                }
            }
            .modifier(Bend(shape: shape, on: bends))
            .overlay {
                shape.strokeBorder(AngularGradient(stops: [
                    .init(color: .white.opacity(0.25), location: 0), .init(color: .white.opacity(dark ? 0.55 : 0.9), location: 0.12), .init(color: .white.opacity(0.2), location: 0.3),
                    .init(color: .white.opacity(dark ? 0.8 : 1), location: 0.6), .init(color: .white.opacity(dark ? 0.6 : 1), location: 0.72), .init(color: .white.opacity(0.25), location: 1),
                ], center: .center), lineWidth: 1.2).allowsHitTesting(false)
            }
            .background {
                if lifted { shape.stroke(.black.opacity(dark ? 0.6 : 0.28), lineWidth: 3).blur(radius: 7).offset(y: 5) }
            }
    }
}

private struct Bend: ViewModifier {
    let shape: RoundedRectangle
    let on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if on, #available(macOS 26, *) { content.glassEffect(.clear, in: shape) } else { content }
        #else
        content
        #endif
    }
}

private extension View {
    func onSize(_ action: @escaping (CGSize) -> Void) -> some View {
        background(GeometryReader { g in
            Color.clear.onAppear { action(g.size) }.onChange(of: g.size) { _, new in action(new) }
        })
    }
}

/// The panel of the menu bar in the look "Стекло". A popover of the system has a matte back that can't be taken off,
/// so this is a window of its own, all of clear glass.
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
        let size = NSHostingView(rootView: view.fixedSize()).fittingSize
        // The size goes one way, from the contents to the window, and after the layout: both ways at once could loop.
        let host = NSHostingView(rootView: view.fixedSize().onSize { [weak self] in self?.fit($0) }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top))
        host.sizingOptions = []
        contentView = Self.glass(host)
        delegate = self
        let area = (screen ?? .main)?.visibleFrame ?? .zero
        top = NSPoint(x: min(max(anchor.midX - size.width / 2, area.minX + 8), area.maxX - size.width - 8), y: anchor.minY - 6)
        setContentSize(size)
        setFrameTopLeftPoint(top)
    }

    private static func glass(_ host: NSView) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let g = NSGlassEffectView()
            g.style = .clear
            g.cornerRadius = 26
            // Clear glass over a bright desktop leaves the text unreadable, a little of the theme's colour helps.
            g.tintColor = NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .black.withAlphaComponent(0.35) : .white.withAlphaComponent(0.4) }
            g.contentView = host
            return g
        }
        #endif
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 26
        v.layer?.masksToBounds = true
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
