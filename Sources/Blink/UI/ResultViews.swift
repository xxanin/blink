import AppKit

/// A label added onto the glass (plus-lighter) in dark, as Spotlight draws text. AppKit gives labels in glass its
/// own vibrancy filter instead, which darkens text over the selection, so that is turned off.
final class BlendedLabel: NSTextField {
    init() {
        super.init(frame: .zero)
        // What NSTextField(labelWithString:) sets up, which it doesn't do for subclasses.
        isBezeled = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Off for color emoji, which adding washes out.
    var blends = true { didSet { blend() } }

    override var allowsVibrancy: Bool { false }

    override func layout() {
        super.layout()
        blend()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        blend()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        blend()
    }

    /// Only in dark: the vibrant dark colors are made for adding; light has no measured counterpart yet.
    private func blend() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.compositingFilter = dark && blends ? "plusL" : nil
    }
}

final class ResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ResultCell")

    private let icon = NSImageView()
    private let emoji = BlendedLabel()
    private let title = BlendedLabel()
    private let subtitle = BlendedLabel()
    private let accessory = BlendedLabel()
    private let textStack: NSStackView

    override init(frame: NSRect) {
        let titleRow = NSStackView(views: [emoji, title])
        titleRow.alignment = .firstBaseline
        titleRow.spacing = 6
        textStack = NSStackView(views: [titleRow, subtitle])
        super.init(frame: frame)
        identifier = Self.id

        emoji.blends = false
        emoji.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingTail
        title.textColor = .labelColor
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: 15)
        subtitle.textColor = .tertiaryLabelColor
        accessory.alignment = .right
        accessory.setContentCompressionResistancePriority(.required, for: .horizontal)
        accessory.setContentHuggingPriority(.required, for: .horizontal)
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subtitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textStack.orientation = .vertical
        textStack.alignment = .leading
        textStack.spacing = 0

        for v in [icon, textStack, accessory] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            // Icons.size canvas around Spotlight's 36 pt icon box at x 18; text at x 69.
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: 36),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Icons.size.width),
            icon.heightAnchor.constraint(equalToConstant: Icons.size.height),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 69),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            accessory.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: 12),
            accessory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: ResultItem) {
        switch item.icon {
        case .file(let path): icon.image = Icons.file(path)
        case .image(let img): icon.image = img
        }
        title.font = item.prominent ? .systemFont(ofSize: 22, weight: .semibold) : .systemFont(ofSize: 17)
        let lead = Self.leadingEmoji(item.title)
        emoji.stringValue = lead ?? ""
        emoji.font = title.font
        emoji.isHidden = lead == nil
        title.stringValue = lead.map { String(item.title.dropFirst($0.count).drop { $0 == " " }) } ?? item.title
        subtitle.stringValue = item.subtitle ?? ""
        subtitle.isHidden = item.subtitle == nil
    }

    private static func leadingEmoji(_ s: String) -> String? {
        guard let c = s.first, c.unicodeScalars.contains(where: { $0.properties.isEmojiPresentation || $0 == "\u{FE0F}" })
        else { return nil }
        return String(c)
    }

    /// The selected row's actions in keycaps; the other rows' ⌘N as plain text, like menu shortcuts.
    func setAccessory(_ text: String, selected: Bool) {
        accessory.attributedStringValue = selected ? KeyHints.attributed(text, size: 11) : NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
    }
}

/// Spotlight's selection and divider fill: grey added onto the glass (plus-lighter) in dark; light has no
/// measured counterpart yet, so it keeps a faint label-colored fill.
final class GlassPlate: NSView {
    init(radius: CGFloat = 0) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = dark ? CGColor(srgbRed: 0.137, green: 0.137, blue: 0.137, alpha: 1) : NSColor.labelColor.withAlphaComponent(0.09).cgColor
        layer?.compositingFilter = dark ? "plusL" : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Spotlight's selection: a 620 × 56 plate, radius 18. Text colors stay unchanged.
final class ResultRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("ResultRow")
    private let plate = GlassPlate(radius: 18)

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.id
        plate.isHidden = true
        addSubview(plate, positioned: .below, relativeTo: nil) // under the cell
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool { didSet { plate.isHidden = !isSelected } }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func layout() {
        super.layout()
        plate.frame = bounds.insetBy(dx: 10, dy: 1)
    }
}
