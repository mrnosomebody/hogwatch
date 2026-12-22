import HogCore
import SwiftUI

/// The looks of the app. Each has its own cards, charts and table, not only colours.
enum LookID: String, CaseIterable, Identifiable {
    case system, cargo, orbit, paper, dots, console
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "Стандартное"
        case .cargo: "Груз"
        case .orbit: "Орбита"
        case .paper: "Бумага"
        case .dots: "Точки"
        case .console: "Пульт"
        }
    }
}

private func hex(_ v: UInt32, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: alpha)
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
    var mono = false

    var custom: Bool { id != .system }

    func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: mono ? .monospaced : .default)
    }

    func tableFont(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        mono ? .monospacedSystemFont(ofSize: size - 0.5, weight: weight) : .monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    /// Bar behind a number of the table and lines of the charts.
    func bar(_ metric: Metric) -> NSColor {
        switch id {
        case .system: metric.color
        case .console: metric == .cpu ? hex(0xE8636B) : (metric == .memory ? hex(0xE9A94B) : hex(0x4CC38A))
        default: accent
        }
    }

    static func named(_ id: LookID) -> Look {
        switch id {
        case .system:
            return Look(id: .system)
        case .cargo:
            let ink = Ink(main: hex(0x1D1D1B), dim: hex(0x4A4220), faint: hex(0x6B6130))
            return Look(id: .cargo, dark: false, onWindow: ink, onPanel: ink,
                        onTable: Ink(main: hex(0xF4F0E1), dim: hex(0xA9A594), faint: hex(0x7D7A6E)),
                        panel: hex(0xF9D648), line: hex(0x1D1D1B), accent: hex(0xF9D648), onAccent: hex(0x1D1D1B),
                        danger: hex(0x1D1D1B), onDanger: hex(0xF9D648), table: hex(0x1D1D1B), stripe: hex(0x252523), header: hex(0x2E2E2B),
                        selection: hex(0xF9D648), onSelection: hex(0x1D1D1B), corner: 0)
        case .orbit:
            return Look(id: .orbit, dark: true, onWindow: Ink(main: hex(0xC5D9C6), dim: hex(0x93A394), faint: hex(0x6F7B70)),
                        onPanel: Ink(main: hex(0x262626), dim: hex(0x4B544C), faint: hex(0x6B766C)),
                        onTable: Ink(main: hex(0xD5E3D5), dim: hex(0x93A394), faint: hex(0x6F7B70)),
                        panel: hex(0xC5D9C6), line: hex(0xC5D9C6), accent: hex(0xFF6D3F), onAccent: hex(0x262626),
                        danger: hex(0xFF6D3F), onDanger: hex(0x262626), table: hex(0x2A2A2A), stripe: hex(0x303030), header: hex(0x2A2A2A),
                        selection: hex(0xFF6D3F), onSelection: hex(0x262626), corner: 2)
        case .paper:
            let ink = Ink(main: hex(0x2B2622), dim: hex(0x6A6056), faint: hex(0x8D8377))
            return Look(id: .paper, dark: false, onWindow: ink, onPanel: ink, onTable: ink,
                        panel: hex(0xF5F0E7), line: hex(0xD8CDBD), accent: hex(0xA85A33), onAccent: .white,
                        danger: hex(0xA85A33), onDanger: .white, table: hex(0xF5F0E7), stripe: hex(0xEFE8DC), header: hex(0xE9E1D4),
                        selection: hex(0xA85A33), onSelection: .white, corner: 4, floatingTable: true)
        case .dots:
            let ink = Ink(main: hex(0xF2F0ED), dim: hex(0xA39F9A), faint: hex(0x6E6B68))
            return Look(id: .dots, dark: true, onWindow: Ink(main: hex(0xFBF5EE), dim: hex(0xDDD0C3), faint: hex(0xA39F9A)), onPanel: ink, onTable: ink,
                        panel: hex(0x121314), line: hex(0x2B2B2C), accent: hex(0xFF5226), onAccent: hex(0x121314),
                        danger: hex(0xFF5226), onDanger: hex(0x121314), table: hex(0x121314), stripe: hex(0x17181A), header: hex(0x121314),
                        selection: hex(0xF2F0ED), onSelection: hex(0x121314), corner: 14, floatingTable: true, mono: true)
        case .console:
            let ink = Ink(main: hex(0xF7F3F0), dim: hex(0xC9C0BA), faint: hex(0x958C86))
            return Look(id: .console, dark: true, onWindow: Ink(main: .white, dim: hex(0xEFE9E5), faint: hex(0xC9C0BA)), onPanel: ink, onTable: ink,
                        panel: hex(0x3E3936, 0.88), line: hex(0xFFFFFF, 0.14), accent: hex(0xE9A94B), onAccent: hex(0x2B2725),
                        danger: hex(0xC2434D), onDanger: .white, table: hex(0x3E3936), stripe: hex(0x443F3C), header: hex(0x4B4542),
                        selection: hex(0x6B625D), onSelection: .white, corner: 14, floatingTable: true)
        }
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
        case .cargo: look.accent.ui
        case .orbit: look.table.ui
        case .paper: LinearGradient(colors: [hex(0xF1EBE1).ui, hex(0xE6DDCF).ui], startPoint: .topLeading, endPoint: .bottomTrailing)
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
        case .cargo:
            let ink = active ? Ink(main: look.accent, dim: hex(0xD9C97F), faint: hex(0xA9A594)) : look.onPanel
            content.ink(ink)
                .background(active ? look.line.ui : look.panel.ui)
                .overlay(Rectangle().strokeBorder(look.line.ui, lineWidth: 1))
                .overlay(alignment: .bottom) { look.line.ui.frame(height: 3) }
        case .orbit:
            content.ink(look.onPanel).background(active ? look.accent.ui : look.panel.ui, in: shape)
        case .paper:
            // Folded paper: light from the upper left, a bevelled edge and a soft shadow.
            content.ink(look.onPanel)
                .background(LinearGradient(colors: [hex(0xFBF8F2).ui, hex(0xEEE6DA).ui], startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
                .overlay(shape.strokeBorder(LinearGradient(colors: [.white, hex(0xCFC2B0).ui], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 2))
                .overlay(shape.inset(by: 2).strokeBorder(look.accent.ui.opacity(active ? 1 : 0), lineWidth: 2))
                .shadow(color: hex(0x5A4630).ui.opacity(0.24), radius: active ? 8 : 5, x: 2, y: active ? 5 : 3)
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
                    .foregroundStyle(danger ? look.onDanger.ui : ink.main.ui)
                    .modifier(ButtonFace(danger: danger))
                    .contentShape(.rect)
            }
            .buttonStyle(PressStyle())
            .opacity(enabled ? 1 : 0.4)
        } else {
            Button(title, role: danger ? .destructive : nil, action: action)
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
        let shape = RoundedRectangle(cornerRadius: look.id == .orbit || look.id == .dots ? 20 : min(look.corner, 8))
        if look.id == .paper {
            let colors = danger ? [hex(0xB9683F), hex(0x99502C)] : [hex(0xFBF8F2), hex(0xE9E0D2)]
            content.background(LinearGradient(colors: colors.map(\.ui), startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
                .overlay(shape.strokeBorder(danger ? hex(0xD08A63).ui : Color.white, lineWidth: 1))
                .shadow(color: hex(0x5A4630).ui.opacity(0.3), radius: 2, x: 1, y: 2)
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
        if look.custom {
            HStack(spacing: look.id == .cargo ? 0 : 4) {
                ForEach(options, id: \.0) { option in
                    let on = option.0 == value
                    Button { value = option.0 } label: {
                        Text(option.1).font(look.font(large ? 13 : 12, on ? .bold : .medium))
                            .padding(.horizontal, large ? 14 : 10).padding(.vertical, large ? 6 : 5)
                            .foregroundStyle(on ? chosen.text : ink.main.ui)
                            .background(on ? chosen.fill : .clear, in: RoundedRectangle(cornerRadius: radius))
                            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(ink.main.ui.opacity(look.id == .cargo ? 1 : 0), lineWidth: 1))
                            .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(look.id == .paper || look.id == .console ? 3 : 0)
            .background(look.id == .paper || look.id == .console ? Color.black.opacity(look.id == .paper ? 0.07 : 0.22) : .clear, in: RoundedRectangle(cornerRadius: radius + 3))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
        } else {
            Picker(label, selection: $value) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    private var radius: CGFloat {
        switch look.id {
        case .orbit, .dots: 20
        case .console: 9
        default: look.corner
        }
    }

    private var chosen: (fill: Color, text: Color) {
        switch look.id {
        case .cargo: (look.line.ui, look.accent.ui)
        case .orbit: (look.panel.ui, look.onPanel.main.ui)
        case .dots: (look.onPanel.main.ui, look.panel.ui)
        case .console: (hex(0xF7F3F0).ui, hex(0x2B2725).ui)
        default: (look.accent.ui, look.onAccent.ui)
        }
    }
}

struct SearchField: View {
    @Environment(\.look) private var look
    @Environment(\.ink) private var ink
    let prompt: String
    @Binding var text: String

    var body: some View {
        if look.custom {
            let shape = RoundedRectangle(cornerRadius: look.id == .orbit || look.id == .dots ? 20 : min(look.corner, 9))
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.caption).dim()
                TextField(prompt, text: $text, prompt: Text(prompt).foregroundStyle(ink.dim.ui)).textFieldStyle(.plain).font(look.font(12))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.black.opacity(look.dark == true ? 0.25 : 0.05), in: shape)
            .overlay(shape.strokeBorder(ink.main.ui.opacity(look.id == .cargo ? 1 : 0.25), lineWidth: 1))
        } else {
            TextField(prompt, text: $text).textFieldStyle(.roundedBorder)
        }
    }
}
