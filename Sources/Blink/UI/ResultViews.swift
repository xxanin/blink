import AppKit

// Added onto the glass (plus-lighter) in dark like Spotlight's text; AppKit's own vibrancy darkens it over the
// selection, so that is turned off.
final class BlendedLabel: NSTextField {
    init() {
        super.init(frame: .zero)
        // NSTextField(labelWithString:) doesn't set these up for subclasses.
        isBezeled = false
        drawsBackground = false
        isEditable = false
        isSelectable = false
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    // Off for color emoji, which adding washes out.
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

    private func blend() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.compositingFilter = dark && blends ? "plusL" : nil
    }
}

final class ResultCell: NSTableCellView {
    static let id = NSUserInterfaceItemIdentifier("ResultCell")
    private static let emojiSpacing: CGFloat = 6
    private static let subtitleFontSize: CGFloat = 15
    private static let titleFontSize: CGFloat = 17
    private static let prominentTitleFontSize: CGFloat = 22
    private static let accessoryFontSize: CGFloat = 11
    private static let iconCenterX: CGFloat = 36
    private static let textLeading: CGFloat = 69
    private static let accessoryGap: CGFloat = 12
    private static let accessoryTrailing: CGFloat = 20

    private let icon = NSImageView()
    private let emoji = BlendedLabel()
    private let title = BlendedLabel()
    private let subtitle = BlendedLabel()
    private let accessory = BlendedLabel()
    private let textStack: NSStackView

    override init(frame: NSRect) {
        let titleRow = NSStackView(views: [emoji, title])
        titleRow.alignment = .firstBaseline
        titleRow.spacing = Self.emojiSpacing
        textStack = NSStackView(views: [titleRow, subtitle])
        super.init(frame: frame)
        identifier = Self.id

        emoji.blends = false
        emoji.setContentCompressionResistancePriority(.required, for: .horizontal)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.lineBreakMode = .byTruncatingTail
        title.textColor = .labelColor
        subtitle.lineBreakMode = .byTruncatingTail
        subtitle.font = .systemFont(ofSize: Self.subtitleFontSize)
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
            icon.centerXAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconCenterX),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Icons.size.width),
            icon.heightAnchor.constraint(equalToConstant: Icons.size.height),
            textStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textLeading),
            textStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            accessory.leadingAnchor.constraint(greaterThanOrEqualTo: textStack.trailingAnchor, constant: Self.accessoryGap),
            accessory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.accessoryTrailing),
            accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ item: ResultItem) {
        switch item.icon {
        case .file(let path): icon.image = Icons.file(path)
        case .image(let img): icon.image = img
        }
        title.font = item.prominent ? .systemFont(ofSize: Self.prominentTitleFontSize, weight: .semibold) : .systemFont(ofSize: Self.titleFontSize)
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

    func setAccessory(_ text: String, selected: Bool) {
        accessory.attributedStringValue = selected ? KeyHints.attributed(text, size: Self.accessoryFontSize) : NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: Self.accessoryFontSize), .foregroundColor: NSColor.tertiaryLabelColor,
        ])
    }
}

// Spotlight's dark fill is grey added onto the glass; light isn't measured yet, so it keeps a faint fill.
final class GlassPlate: NSView {
    private static let darkGrey: CGFloat = 0.137
    private static let lightAlpha: CGFloat = 0.09

    init(radius: CGFloat = 0) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = radius
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        layer?.backgroundColor = dark ? CGColor(srgbRed: Self.darkGrey, green: Self.darkGrey, blue: Self.darkGrey, alpha: 1)
            : NSColor.labelColor.withAlphaComponent(Self.lightAlpha).cgColor
        layer?.compositingFilter = dark ? "plusL" : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

final class ResultRowView: NSTableRowView {
    static let id = NSUserInterfaceItemIdentifier("ResultRow")
    private static let plateRadius: CGFloat = 18
    private static let plateInsetX: CGFloat = 10
    private let plate = GlassPlate(radius: plateRadius)

    override init(frame: NSRect) {
        super.init(frame: frame)
        identifier = Self.id
        plate.isHidden = true
        addSubview(plate, positioned: .below, relativeTo: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }
    override var isSelected: Bool { didSet { plate.isHidden = !isSelected } }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func layout() {
        super.layout()
        plate.frame = bounds.insetBy(dx: Self.plateInsetX, dy: 1)
    }
}
