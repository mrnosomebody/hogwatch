import HogCore
import SwiftUI

/// The looks of the app. Each has its own cards, charts and table, not only colours.
enum LookID: String, CaseIterable, Identifiable {
    case system, glass, dots, console
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Стандартное"
        case .glass: "Стекло"
        case .dots: "Точки"
        case .console: "Пульт"
        }
    }
}

private func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
}

/// One colour for the light theme and one for the dark.
private func pair(_ light: NSColor, _ dark: NSColor) -> NSColor {
    NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
}

/// Text on a surface: main, secondary, faint.
struct Ink {
    let main, dim, faint: NSColor
}

struct Look {
    let id: LookID
    var dark: Bool?
    /// Text on the window, on panels (inspector, system tiles) and in the table.
    var onWindow = Ink(main: .labelColor, dim: .secondaryLabelColor, faint: .tertiaryLabelColor)
    var onPanel = Ink(main: .labelColor, dim: .secondaryLabelColor, faint: .tertiaryLabelColor)
    var onTable = Ink(main: .labelColor, dim: .secondaryLabelColor, faint: .tertiaryLabelColor)
    var panel: NSColor = .quaternarySystemFill
    var line: NSColor = .separatorColor
    var accent: NSColor = .controlAccentColor
    var onAccent: NSColor = .white
    var danger: NSColor = .systemRed
    var onDanger: NSColor = .white
    var table: NSColor = .clear
    var stripe: NSColor = .clear
    var header: NSColor = .clear
    var selection: NSColor = .selectedContentBackgroundColor
    var onSelection: NSColor = .alternateSelectedControlTextColor
    var corner: CGFloat = 10
    /// The table sits in its own rounded sheet instead of touching the window's edges.
    var floatingTable = false
    /// Inside something that is glass already: glass on glass turns to mud.
    var onGlass = false
    /// Download and upload.
    var down: NSColor = .systemBlue
    var up: NSColor = .systemOrange

    var custom: Bool { id != .system }

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .ui(size, weight)
    }

    func tableFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        .ui(size, weight)
    }

    /// Bar behind a number of the table and lines of the charts.
    func bar(_ metric: Metric) -> NSColor {
        switch id {
        case .system, .glass: metric.color
        case .console: metric == .cpu ? hex(0xE8636B) : (metric == .memory ? hex(0xE9A94B) : hex(0x4CC38A))
        default: accent
        }
    }

    static func named(_ id: LookID) -> Look {
        switch id {
        case .system:
            return Look(id: .system)
        case .glass:
            let second = pair(hex(0x3A3554), hex(0xC9C6DD)), ink = Ink(main: pair(hex(0x17142B), .white), dim: second, faint: second.withAlphaComponent(0.7))
            return Look(id: .glass, onWindow: ink, onPanel: ink, onTable: ink, line: pair(hex(0x3A3554, 0.2), hex(0xFFFFFF, 0.2)),
                        accent: pair(hex(0x5A48E8), hex(0x8C7BFF)), onAccent: .white, danger: hex(0xE5484D), table: .clear, stripe: pair(hex(0xFFFFFF, 0.22), hex(0xFFFFFF, 0.05)),
                        // Rows pass under the header, so it is nearly opaque.
                        header: pair(hex(0xEFEAF8, 0.96), hex(0x2A2748, 0.96)), selection: pair(hex(0x5A48E8, 0.85), hex(0x7564F0, 0.85)), onSelection: .white,
                        corner: 20, floatingTable: true)
        case .dots:
            let ink = Ink(main: hex(0xF2F0ED), dim: hex(0xA39F9A), faint: hex(0x6E6B68))
            return Look(id: .dots, dark: true, onWindow: Ink(main: hex(0xFBF5EE), dim: hex(0xDDD0C3), faint: hex(0xA39F9A)), onPanel: ink, onTable: ink,
                        panel: hex(0x121314), line: hex(0x2B2B2C), accent: hex(0xFF5226), onAccent: hex(0x121314),
                        danger: hex(0xFF5226), onDanger: hex(0x121314), table: hex(0x121314), stripe: hex(0x17181A), header: hex(0x121314),
                        selection: hex(0xF2F0ED), onSelection: hex(0x121314), corner: 14, floatingTable: true, down: hex(0xF2F0ED), up: hex(0xFF5226))
        case .console:
            let ink = Ink(main: hex(0xF7F3F0), dim: hex(0xC9C0BA), faint: hex(0x958C86))
            return Look(id: .console, dark: true, onWindow: Ink(main: .white, dim: hex(0xEFE9E5), faint: hex(0xC9C0BA)), onPanel: ink, onTable: ink,
                        panel: hex(0x3E3936, 0.88), line: hex(0xFFFFFF, 0.14), accent: hex(0xE9A94B), onAccent: hex(0x2B2725),
                        danger: hex(0xC2434D), onDanger: .white, table: hex(0x3E3936), stripe: hex(0x443F3C), header: hex(0x4B4542),
                        selection: hex(0x6B625D), onSelection: .white, corner: 14, floatingTable: true, down: hex(0x4CC38A), up: hex(0xE9A94B))
        }
    }
}

/// Montserrat for words and DIN, which every Mac has, for large numbers. Montserrat is ours: a copy with
/// Latin and Cyrillic only and digits of equal width, 50 KB a weight. Without the file the system font is used.
private func face(_ heavy: Int) -> String { "HogMontserrat-" + ["Regular", "Medium", "SemiBold", "Bold"][heavy] }

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom(face(weight == .bold ? 3 : (weight == .semibold ? 2 : (weight == .medium ? 1 : 0))), fixedSize: size)
    }

    static func digits(_ size: CGFloat) -> Font { .custom("DINAlternate-Bold", fixedSize: size) }
}

extension NSFont {
    static func ui(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont(name: face(weight == .bold ? 3 : (weight == .semibold ? 2 : (weight == .medium ? 1 : 0))), size: size) ?? .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }
}

extension NSColor { var ui: Color { Color(nsColor: self) } }

private struct InkKey: EnvironmentKey { static let defaultValue = Look.named(.system).onWindow }
extension EnvironmentValues {
    var ink: Ink {
        get { self[InkKey.self] }
        set { self[InkKey.self] = newValue }
    }
}

private struct Dim: ViewModifier {
    @Environment(\.ink) private var ink
    func body(content: Content) -> some View { content.foregroundStyle(ink.dim.ui) }
}

private struct LookKey: EnvironmentKey { static let defaultValue = Look.named(.system) }
extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

extension View {
    /// Text of the views inside follows the surface they lie on.
    func ink(_ i: Ink) -> some View { foregroundStyle(i.main.ui).environment(\.ink, i) }

    /// Secondary text: the system's own would only thin the main colour, too pale on coloured panels.
    func dim() -> some View { modifier(Dim()) }

    func surface(active: Bool = false) -> some View { modifier(Surface(active: active)) }
}

struct WindowBackground: View {
    @Environment(\.look) private var look
    var body: some View {
        switch look.id {
        case .system: Color(nsColor: .windowBackgroundColor)
        case .glass: GlassBackdrop()
        case .dots: LinearGradient(colors: [hex(0x8A6244).ui, hex(0x3A2D25).ui, hex(0x191817).ui], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .console: LinearGradient(colors: [hex(0x857A74).ui, hex(0x625954).ui], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// A panel or a card in the material of the look.
struct Surface: ViewModifier {
    @Environment(\.look) private var look
    var active = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look.corner)
        switch look.id {
        case .system:
            content.background(look.accent.ui.opacity(active ? 0.12 : 0), in: shape)
                .background(.quaternary.opacity(0.4), in: shape)
                .overlay(shape.strokeBorder(look.accent.ui.opacity(active ? 0.8 : 0), lineWidth: 1.5))
        case .glass:
            content.modifier(GlassPiece(radius: look.corner, bends: !look.onGlass, lifted: !look.onGlass))
                .overlay(shape.strokeBorder(look.accent.ui.opacity(active ? 0.85 : 0), lineWidth: 2))
        case .dots:
            content.ink(look.onPanel).background(look.panel.ui, in: shape)
                .overlay(shape.strokeBorder(active ? look.accent.ui : Color.white.opacity(0.07), lineWidth: active ? 1.5 : 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        case .console:
            content.ink(look.onPanel).background(look.panel.ui, in: shape)
                .overlay(shape.strokeBorder(active ? look.accent.ui : look.line.ui, lineWidth: active ? 1.5 : 1))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
        }
    }
}

// MARK: Controls

struct ActionButton: View {
    @Environment(\.look) private var look
    @Environment(\.ink) private var ink
    @Environment(\.isEnabled) private var enabled
    let title: String
    var danger = false
    var small = false
    let action: () -> Void

    var body: some View {
        if look.custom {
            Button(action: action) {
                Text(title).font(look.font(small ? 11 : 12, .semibold))
                    .padding(.horizontal, small ? 8 : 14).padding(.vertical, small ? 3 : 6)
                    .foregroundStyle(danger ? look.onDanger.ui : ink.main.ui).lineLimit(1).fixedSize()
                    .modifier(ButtonFace(danger: danger))
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .opacity(enabled ? 1 : 0.4)
        } else {
            Button(role: danger ? .destructive : nil, action: action) { Text(title).font(.ui(small ? 11 : 12, .medium)) }
                .tint(danger ? .red : nil)
                .controlSize(small ? .small : .regular)
        }
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct ButtonFace: ViewModifier {
    @Environment(\.look) private var look
    @Environment(\.ink) private var ink
    let danger: Bool
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: look.id == .dots ? 20 : min(look.corner, 8))
        if look.id == .glass {
            content.modifier(GlassPiece(radius: 20, tint: danger ? look.danger.ui : nil, bends: false, lifted: false))
        } else if danger {
            content.background(look.danger.ui, in: shape)
        } else {
            content.background(look.id == .console ? Color.black.opacity(0.22) : .clear, in: shape)
                .overlay(shape.strokeBorder(ink.main.ui.opacity(look.id == .console ? 0.2 : 0.9), lineWidth: 1))
        }
    }
}

/// A choice of one among a few.
struct Segments<T: Hashable>: View {
    @Environment(\.look) private var look
    @Environment(\.ink) private var ink
    let label: String
    let options: [(T, String)]
    @Binding var value: T
    var large = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options, id: \.0) { option in
                let on = option.0 == value
                Button { value = option.0 } label: {
                    Text(option.1).font(look.font(large ? 12.5 : 12, on ? .bold : .medium)).lineLimit(1).fixedSize()
                        .padding(.horizontal, large ? 11 : 10).padding(.vertical, large ? 6 : 5)
                        .foregroundStyle(on ? chosen.text : ink.main.ui)
                        .modifier(Chosen(on: on, fill: chosen.fill, radius: radius))
                        .contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(look.id != .dots ? 3 : 0)
        .modifier(Tray(radius: radius + 3))
        .background(look.id == .system || look.id == .console ? (look.dark != true ? ink.main.ui.opacity(0.07) : Color.black.opacity(0.22)) : .clear, in: RoundedRectangle(cornerRadius: radius + 3))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private var radius: CGFloat {
        switch look.id {
        case .dots, .glass: 20
        case .console: 9
        case .system: 7
        }
    }

    private var chosen: (fill: Color, text: Color) {
        switch look.id {
        case .dots: (look.onPanel.main.ui, look.panel.ui)
        case .console: (hex(0xF7F3F0).ui, hex(0x2B2725).ui)
        default: (look.accent.ui, look.onAccent.ui)
        }
    }
}

/// The chosen one is a lens of coloured glass.
private struct Chosen: ViewModifier {
    @Environment(\.look) private var look
    let on: Bool
    let fill: Color
    let radius: CGFloat
    func body(content: Content) -> some View {
        if look.id == .glass, on { content.modifier(GlassPiece(radius: radius, tint: fill, bends: false, lifted: false)) }
        else { content.background(on ? fill : .clear, in: RoundedRectangle(cornerRadius: radius)) }
    }
}

private struct Tray: ViewModifier {
    @Environment(\.look) private var look
    let radius: CGFloat
    func body(content: Content) -> some View {
        if look.id == .glass { content.modifier(GlassPiece(radius: radius, bends: !look.onGlass, lifted: !look.onGlass)) } else { content }
    }
}

struct SearchField: View {
    @Environment(\.look) private var look
    @Environment(\.ink) private var ink
    let prompt: String
    @Binding var text: String

    var body: some View {
        if look.custom {
            let shape = RoundedRectangle(cornerRadius: look.id == .dots ? 20 : min(look.corner, 9))
            let field = HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.ui(10.5)).dim()
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(ink.dim.ui)).textFieldStyle(.plain).font(look.font(12))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            if look.id == .glass { field.modifier(GlassPiece(radius: 20)) } else {
                field.background(Color.black.opacity(look.dark == true ? 0.25 : 0.05), in: shape)
                    .overlay(shape.strokeBorder(ink.main.ui.opacity(0.25), lineWidth: 1))
            }
        } else {
            TextField(prompt, text: $text).textFieldStyle(.roundedBorder).font(.ui(12))
        }
    }
}
