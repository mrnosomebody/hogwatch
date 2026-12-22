import AppKit
import HogCore
import SwiftUI

/// AppKit table: with six hundred rows refreshed every two seconds SwiftUI's own costs too much processor.
struct ProcessTable: NSViewRepresentable {
    @ObservedObject var store: Store
    let look: Look

    func makeCoordinator() -> Coordinator { Coordinator(store) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = KillTable()
        table.style = .inset
        table.rowHeight = 38
        table.allowsColumnReordering = false
        table.intercellSpacing = NSSize(width: 6, height: 0)
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for metric in Metric.allCases {
            let column = NSTableColumn(identifier: .init(metric.rawValue))
            column.title = metric.title
            column.headerToolTip = metric.hint
            let (width, least): (CGFloat, CGFloat) = switch metric {
            case .name: (270, 200)
            case .cpu, .memory: (96, 84)
            case .disk, .network: (96, 80)
            case .user: (100, 60)
            default: (72, 56)
            }
            column.width = width
            column.minWidth = least
            column.sortDescriptorPrototype = NSSortDescriptor(key: metric.rawValue, ascending: [.name, .user, .pid].contains(metric))
            table.addTableColumn(column)
        }
        let c = context.coordinator
        c.table = table
        table.dataSource = c
        table.delegate = c
        table.onKill = { [weak store] force in store.map { $0.stop($0.selectedRows, force: force) } }
        let menu = NSMenu()
        menu.delegate = c
        table.menu = menu
        table.setAccessibilityLabel("Процессы")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ view: NSScrollView, context: Context) { context.coordinator.show(store, look) }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
        let store: Store
        weak var table: NSTableView?
        private var rows: [Row] = []
        private var peak: [Metric: Double] = [:]
        private var quiet = false
        private var menuRows: [Row] = []
        private var look = Look.named(.system)
        private var dressed: LookID?

        init(_ store: Store) { self.store = store }

        func show(_ store: Store, _ look: Look) {
            guard let table else { return }
            quiet = true
            defer { quiet = false }
            self.look = look
            if dressed != look.id { dress(table) }
            rows = store.visible
            for m in [Metric.cpu, .memory, .gpu, .disk, .network, .watts] { peak[m] = rows.map { $0.value(m) }.max() ?? 0 }
            let descriptor = NSSortDescriptor(key: store.sort.rawValue, ascending: !store.descending)
            if table.sortDescriptors.first != descriptor { table.sortDescriptors = [descriptor] }
            if look.custom {
                for c in table.tableColumns {
                    (c.headerCell as? HeaderCell)?.arrow = c.identifier.rawValue == store.sort.rawValue ? (store.descending ? "▾" : "▴") : ""
                }
                table.headerView?.needsDisplay = true
            }
            table.reloadData()
            let chosen = IndexSet(rows.indices.filter { store.selection.contains(rows[$0].id) })
            if table.selectedRowIndexes != chosen { table.selectRowIndexes(chosen, byExtendingSelection: false) }
        }

        /// Puts the table into the look: background, header and row style.
        private func dress(_ table: NSTableView) {
            dressed = look.id
            table.style = look.floatingTable || !look.custom ? .inset : .fullWidth
            table.usesAlternatingRowBackgroundColors = !look.custom
            table.backgroundColor = look.custom ? look.table : .controlBackgroundColor
            table.headerView = look.custom ? HeaderView(look) : NSTableHeaderView()
            for column in table.tableColumns {
                let metric = Metric(rawValue: column.identifier.rawValue)!
                let cell = look.custom ? HeaderCell(textCell: metric.title) : NSTableHeaderCell(textCell: metric.title)
                (cell as? HeaderCell)?.lookID = look.id
                cell.alignment = metric == .name || metric == .user ? .left : .right
                column.headerCell = cell
            }
            // The square above the scroller would stay white.
            table.cornerView = look.custom ? Corner(look.header) : NSTableView().cornerView
            table.enclosingScrollView?.tile()
        }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            look.custom ? LookRow(look, odd: row % 2 == 1) : nil
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let metric = Metric(rawValue: column.identifier.rawValue), rows.indices.contains(row) else { return nil }
            let r = rows[row]
            if metric == .name {
                let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NameCell ?? NameCell(column.identifier)
                cell.show(r, look, about: store.about(r), note: Docker.isEngine(r.main) ? store.culprit : nil)
                return cell
            }
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? ValueCell ?? ValueCell(column.identifier)
            let top = peak[metric] ?? 0
            cell.show(metric.text(r), share: top > 0 ? r.value(metric) / top : 0, color: look.bar(metric), leading: metric == .user, look)
            return cell
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !quiet, let table else { return }
            store.selection = Set(table.selectedRowIndexes.filter(rows.indices.contains).map { rows[$0].id })
        }

        func tableView(_ tableView: NSTableView, sortDescriptorsDidChange old: [NSSortDescriptor]) {
            guard !quiet, let d = tableView.sortDescriptors.first, let m = d.key.flatMap(Metric.init(rawValue:)) else { return }
            store.setSort(m, descending: !d.ascending)
        }

        // The rows are remembered when the menu opens: the table may be sorted anew underneath it.
        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let table, rows.indices.contains(table.clickedRow) else { return }
            let clicked = rows[table.clickedRow]
            menuRows = store.selection.contains(clicked.id) ? store.selectedRows : [clicked]
            func add(_ title: String, _ action: Selector) {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            add("Завершить", #selector(end))
            add("Убить принудительно", #selector(kill))
            menu.addItem(.separator())
            if menuRows.allSatisfy(\.main.stopped) { add("Продолжить", #selector(resume)) }
            else { add("Приостановить", #selector(pause)) }
            if menuRows.allSatisfy(\.main.tamed) { add("Вернуть полную скорость", #selector(untame)) }
            else { add("Перевести на экономные ядра", #selector(tame)) }
            menu.addItem(.separator())
            add("Показать в Finder", #selector(reveal))
            add("Скопировать PID", #selector(copyPid))
        }

        @objc private func end() { store.stop(menuRows, force: false) }
        @objc private func kill() { store.stop(menuRows, force: true) }
        @objc private func pause() { store.freeze(menuRows) }
        @objc private func tame() { store.tame(menuRows, true) }
        @objc private func untame() { store.tame(menuRows, false) }
        @objc private func resume() { store.resume(menuRows) }
        @objc private func reveal() { store.reveal(menuRows) }
        @objc private func copyPid() { store.copyPids(menuRows) }
    }
}

extension Store {
    func reveal(_ rows: [Row]) {
        let urls = rows.compactMap { $0.isGroup ? $0.main.appPath : $0.main.path }.filter { !$0.isEmpty }.map { URL(fileURLWithPath: $0) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPids(_ rows: [Row]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rows.flatMap(\.procs).map { "\($0.pid)" }.joined(separator: " "), forType: .string)
    }
}

/// Delete ends the selected, with Option it kills.
final class KillTable: NSTableView {
    var onKill: ((Bool) -> Void)?
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 51 || event.keyCode == 117 { onKill?(event.modifierFlags.contains(.option)) } else { super.keyDown(with: event) }
    }
}

final class NameCell: NSTableCellView {
    private let icon = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let about = NSTextField(labelWithString: "")

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
        textField = label
        label.lineBreakMode = .byTruncatingTail
        label.font = .ui(12.5, .medium)
        about.font = .ui(10.5)
        about.lineBreakMode = .byTruncatingTail
        about.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.font = .ui(10.5)
        badge.textColor = .secondaryLabelColor
        icon.contentTintColor = .secondaryLabelColor
        let top = NSStackView(views: [label, badge])
        top.spacing = 6
        let lines = NSStackView(views: [top, about])
        lines.orientation = .vertical
        lines.alignment = .leading
        lines.spacing = 1
        let stack = NSStackView(views: [icon, lines])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 22), icon.heightAnchor.constraint(equalToConstant: 22),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private var look = Look.named(.system)

    override var backgroundStyle: NSView.BackgroundStyle { didSet { paint() } }

    private var plain = false

    private func paint() {
        // A tint is ignored in a selected row, so the plain gear is drawn in the colour it needs.
        if plain, look.custom { icon.image = Self.gear(backgroundStyle == .emphasized ? look.onSelection : look.onTable.dim) }
        guard look.custom else {
            label.textColor = .labelColor
            badge.textColor = .secondaryLabelColor
            about.textColor = .secondaryLabelColor
            icon.contentTintColor = .secondaryLabelColor
            return
        }
        let on = backgroundStyle == .emphasized
        label.textColor = on ? look.onSelection : look.onTable.main
        about.textColor = on ? look.onSelection : look.onTable.dim
        badge.textColor = on ? look.onSelection : look.onTable.dim
        icon.contentTintColor = on ? look.onSelection : look.onTable.dim
    }

    private static var gears: [NSColor: NSImage] = [:]
    private static func gear(_ color: NSColor) -> NSImage {
        if let g = gears[color] { return g }
        let g = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)!.withSymbolConfiguration(.init(paletteColors: [color]))!
        g.isTemplate = false
        gears[color] = g
        return g
    }

    func show(_ r: Row, _ look: Look, about what: String, note: String?) {
        self.look = look
        icon.image = Icons.icon(r.main)
        plain = r.main.appPath == nil
        paint()
        label.stringValue = r.name
        about.stringValue = what
        toolTip = r.main.path.isEmpty ? r.name : r.main.path
        badge.stringValue = note ?? (r.main.stopped ? "на паузе" : r.main.tamed && Killer.canFreeze(r.main) ? "усмирён" : (r.procs.count > 1 ? "\(r.procs.count)" : ""))
        badge.isHidden = badge.stringValue.isEmpty
    }
}

/// A number with a bar behind it: how much it is against the largest in the column.
final class ValueCell: NSTableCellView {
    private var text = "", share = 0.0, color = NSColor.systemBlue, leading = false
    private var look = Look.named(.system)

    init(_ id: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        identifier = id
    }

    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    func show(_ text: String, share: Double, color: NSColor, leading: Bool, _ look: Look) {
        self.look = look
        self.text = text
        self.share = share
        self.color = color
        self.leading = leading
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityValue(text)
        needsDisplay = true
    }

    override var backgroundStyle: NSView.BackgroundStyle { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let strong = backgroundStyle == .emphasized
        if share > 0.01, !leading {
            let w = max(3, (bounds.width - 2) * min(1, share))
            (strong ? look.onSelection.withAlphaComponent(0.2) : color.withAlphaComponent(look.dark == true ? 0.32 : 0.22)).setFill()
            NSBezierPath(roundedRect: NSRect(x: bounds.width - w, y: 7, width: w, height: bounds.height - 14), xRadius: min(4, look.corner), yRadius: min(4, look.corner)).fill()
        }
        let dim = text == "–" || text == "0"
        let ink: NSColor = strong ? look.onSelection : (dim ? look.onTable.faint : look.onTable.main)
        let style = NSMutableParagraphStyle()
        style.alignment = leading ? .left : .right
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: look.tableFont(12), .foregroundColor: ink, .paragraphStyle: style,
        ]
        let h = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(in: NSRect(x: 5, y: (bounds.height - h) / 2, width: bounds.width - 10, height: h), withAttributes: attributes)
    }
}

/// Row with the selection colour of the look, the same whether the window is active or not.
final class LookRow: NSTableRowView {
    private let look: Look, odd: Bool

    init(_ look: Look, odd: Bool) {
        self.look = look
        self.odd = odd
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }

    override func drawBackground(in dirtyRect: NSRect) {
        (odd ? look.stripe : look.table).setFill()
        bounds.fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        look.selection.setFill()
        if look.floatingTable { NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 1), xRadius: min(8, look.corner), yRadius: min(8, look.corner)).fill() }
        else { bounds.fill() }
    }
}

final class HeaderCell: NSTableHeaderCell {
    /// Only plain values here: AppKit copies cells byte by byte, and a copy would release colours it never retained.
    var lookID = LookID.system
    /// One sign, so short a string holds no memory of its own either.
    var arrow = ""

    override func draw(withFrame frame: NSRect, in view: NSView) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let on = !arrow.isEmpty, look = Look.named(lookID)
        let text = NSAttributedString(string: on ? "\(stringValue) \(arrow)" : stringValue, attributes: [
            .font: NSFont.ui(11, on ? .bold : .medium),
            .foregroundColor: on ? look.onTable.main : look.onTable.dim, .paragraphStyle: style,
        ])
        let h = text.size().height
        text.draw(in: NSRect(x: frame.minX + 4, y: frame.midY - h / 2, width: frame.width - 11, height: h))
    }
}

final class HeaderView: NSTableHeaderView {
    private let look: Look

    init(_ look: Look) {
        self.look = look
        super.init(frame: NSRect(x: 0, y: 0, width: 100, height: 28))
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        look.header.setFill()
        bounds.fill()
        guard let table = tableView else { return }
        for (i, column) in table.tableColumns.enumerated() { column.headerCell.draw(withFrame: headerRect(ofColumn: i), in: self) }
        look.line.withAlphaComponent(min(0.5, look.line.alphaComponent)).setFill()
        NSRect(x: bounds.minX, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
    }
}

final class Corner: NSView {
    private let color: NSColor
    init(_ color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 28))
        // Views no longer clip by themselves, and the dirty area may be the whole window.
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        bounds.fill()
    }
}
