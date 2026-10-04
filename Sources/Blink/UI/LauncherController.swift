import AppKit

/// Owns the panel, routes queries to providers and handles all keyboard interaction.
final class LauncherController: NSObject {
    let panel = LauncherPanel()

    private let field = NSTextField()
    private let modeIcon = NSImageView()
    private let divider = NSBox()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private var items: [ResultItem] = []

    private let apps = AppProvider()
    private let processes = ProcessProvider()
    private let calculator = CalculatorProvider()
    private let currency = CurrencyProvider()
    private let units = UnitProvider()
    private let timeZones = TimeZoneProvider()
    private let system = SystemProvider()
    let commands = CommandProvider()
    private var providers: [Provider] { [calculator, currency, units, timeZones, apps, system, commands, processes] }

    private static let width: CGFloat = 680
    private static let searchHeight: CGFloat = 58
    private static let rowHeight: CGFloat = 48
    private static let maxVisibleRows = 8
    private static let listPadding: CGFloat = 6
    private var anchor = NSPoint.zero // top-left of the panel on screen

    var onOpenSettings: () -> Void = {} {
        didSet { commands.openSettings = onOpenSettings }
    }

    override init() {
        super.init()
        buildUI()
        // Warm up formatters/symbol rendering so the first real keystroke is instant.
        _ = calculator.results(for: "1+1").first.map { ResultCell().configure($0) }
        _ = currency.results(for: "1 usd eur")
        _ = units.results(for: "1 km")
        _ = timeZones.results(for: "time in utc")
        _ = system.results(for: "wifi")
    }

    // MARK: - Show / hide

    func toggle() {
        panel.isVisible && panel.isKeyWindow ? hide() : show()
    }

    func show() {
        providers.forEach { $0.panelWillShow() }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            anchor = NSPoint(x: (vf.midX - Self.width / 2).rounded(), y: (vf.maxY - vf.height * 0.18).rounded())
        }
        field.stringValue = ""
        update()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func hide() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        providers.forEach { $0.panelDidHide() }
    }

    // MARK: - Querying

    private func update(keepSelection: Bool = false) {
        let previous = table.selectedRow
        let query = field.stringValue
        let killQuery = Self.killQuery(query)

        if let killQuery {
            items = processes.results(for: killQuery)
        } else {
            let q = query.trimmingCharacters(in: .whitespaces)
            let sources: [Provider] = [calculator, currency, units, timeZones, apps, system, commands]
            items = sources
                .flatMap { $0.results(for: q) }
                .sorted { $0.score > $1.score }
            if items.count > 40 { items.removeLast(items.count - 40) }
        }
        setModeIcon(kill: killQuery != nil)

        table.reloadData()
        if !items.isEmpty {
            let row = keepSelection ? min(max(previous, 0), items.count - 1) : 0
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        resize()
    }

    /// "kill chrome" → "chrome"; "kill " → "" (list everything).
    private static func killQuery(_ q: String) -> String? {
        guard q.lowercased().hasPrefix("kill ") else { return nil }
        return String(q.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }

    private func activate(row: Int, alternate: Bool) {
        guard items.indices.contains(row) else { return }
        switch items[row].perform(alternate) {
        case .hide:
            hide()
        case .refresh:
            update(keepSelection: true)
        case .setQuery(let s):
            field.stringValue = s
            field.currentEditor()?.selectedRange = NSRange(location: (s as NSString).length, length: 0)
            update()
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = min(max(table.selectedRow + delta, 0), items.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func accessoryText(for row: Int) -> String {
        if row == table.selectedRow { return items[row].actionHint }
        return row < 9 ? "⌘\(row + 1)" : ""
    }

    private func refreshAccessories() {
        table.enumerateAvailableRowViews { rowView, row in
            (rowView.view(atColumn: 0) as? ResultCell)?.setAccessory(self.accessoryText(for: row))
        }
    }

    @objc private func rowClicked() {
        let alt = NSEvent.modifierFlags.contains(.option)
        activate(row: table.clickedRow, alternate: alt)
    }

    /// Debug: lay out the panel for `query` and render it to PNG (used by --selftest).
    func snapshotPNG(query: String) -> Data? {
        anchor = NSPoint(x: 0, y: 800)
        field.stringValue = query
        update()
        guard let view = panel.contentView else { return nil }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Layout

    private func resize() {
        let rows = min(items.count, Self.maxVisibleRows)
        let listHeight = rows == 0 ? 0 : 1 + Self.listPadding * 2 + CGFloat(rows) * Self.rowHeight
        let height = Self.searchHeight + listHeight
        divider.isHidden = rows == 0
        scroll.isHidden = rows == 0
        panel.setFrame(NSRect(x: anchor.x, y: anchor.y - height, width: Self.width, height: height),
                       display: true)
        panel.invalidateShadow()
    }

    private func setModeIcon(kill: Bool) {
        let name = kill ? "xmark.octagon" : "magnifyingglass"
        guard modeIcon.toolTip != name else { return }
        modeIcon.toolTip = name
        modeIcon.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
        modeIcon.contentTintColor = kill ? .systemRed : .secondaryLabelColor
        field.placeholderString = kill ? "Process name or PID…" : "Search…"
    }

    private func buildUI() {
        let container = NSView()

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 22, weight: .regular)
        field.cell?.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        setModeIcon(kill: false)

        divider.boxType = .separator

        let column = NSTableColumn(identifier: .init("main"))
        column.resizingMask = .autoresizingMask
        column.width = Self.width
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: Self.listPadding, left: 0, bottom: Self.listPadding, right: 0)

        for v in [modeIcon, field, divider, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            modeIcon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            modeIcon.centerYAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight / 2),
            modeIcon.widthAnchor.constraint(equalToConstant: 22),
            field.leadingAnchor.constraint(equalTo: modeIcon.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            field.centerYAnchor.constraint(equalTo: modeIcon.centerYAnchor),
            divider.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        // Low priority so the (hidden) list can't force the window taller than the search bar.
        let bottom = scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        bottom.priority = .dragThatCannotResizeWindow
        bottom.isActive = true

        panel.contentView = Self.makeBackground(containing: container)
        panel.delegate = self
        panel.keyEquivalentHandler = { [weak self] in self?.handleKeyEquivalent($0) ?? false }
    }

    /// Liquid Glass on macOS 26+, vibrant blur with rounded mask before that.
    private static func makeBackground(containing content: NSView) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 24
            glass.contentView = content
            return glass
        }
        let radius: CGFloat = 16
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = roundedMask(radius: radius)
        let border = HairlineBorder(radius: radius)
        for v in [content, border] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: effect.topAnchor),
                v.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
                v.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            ])
        }
        return effect
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    // MARK: - Keyboard

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers else { return false }
        if let n = Int(key), (1...9).contains(n) {
            activate(row: n - 1, alternate: flags.contains(.option))
            return true
        }
        switch key {
        case ",": hide(); onOpenSettings(); return true
        case "w", "q": hide(); return true
        default: return false
        }
    }
}

// MARK: - NSTextFieldDelegate

extension LauncherController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        update()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(1)
        case #selector(NSResponder.moveUp(_:)):
            moveSelection(-1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            moveSelection(Self.maxVisibleRows)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            moveSelection(-Self.maxVisibleRows)
        case #selector(NSResponder.insertNewline(_:)):
            activate(row: table.selectedRow, alternate: false)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): // ⌥↩
            activate(row: table.selectedRow, alternate: true)
        case #selector(NSResponder.cancelOperation(_:)):
            if field.stringValue.isEmpty { hide() } else { field.stringValue = ""; update() }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }
}

// MARK: - Table

extension LauncherController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: ResultCell.id, owner: nil) as? ResultCell ?? ResultCell(frame: .zero)
        cell.configure(items[row])
        cell.setAccessory(accessoryText(for: row))
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        ResultRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshAccessories()
    }
}

// MARK: - Window

extension LauncherController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

/// Subtle 1px edge so the panel separates from busy backgrounds (pre-macOS 26 look).
private final class HairlineBorder: NSView {
    let radius: CGFloat
    init(radius: CGFloat) { self.radius = radius; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }
}
