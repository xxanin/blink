import AppKit

/// Prefixes that switch what the query does. Typing one followed by a space turns it into a chip in front
/// of the text; the query the providers see still starts with the prefix.
enum QueryPrefix: CaseIterable {
    case ask, instruct, kill, files, port, define

    /// What's typed: "?" then a space. The first one is canonical (`prefix`); the rest are shortcuts.
    var triggers: [String] {
        switch self {
        case .ask: ["?"]
        case .instruct: [">"]
        case .kill: ["kill", "k"]
        case .files: ["f"]
        case .port: ["port", "ports"]
        case .define: ["define", "def"]
        }
    }

    /// How the query providers see it.
    var prefix: String { triggers[0] + " " }

    var label: String {
        switch self {
        case .ask: "Ask AI"
        case .instruct: "Instruct"
        case .kill: "Kill"
        case .files: "Files"
        case .port: "Port"
        case .define: "Define"
        }
    }

    var color: NSColor {
        switch self {
        case .ask, .instruct: AIProvider.tint
        case .kill: .systemRed
        case .files: .systemBlue
        case .port: .systemTeal
        case .define: .systemBrown
        }
    }

    /// "? what is x" → (.ask, "?", "what is x").
    static func match(_ text: String) -> (prefix: QueryPrefix, trigger: String, rest: String)? {
        let lower = text.lowercased()
        for p in allCases {
            for t in p.triggers where lower.hasPrefix(t + " ") {
                return (p, t, String(text.dropFirst(t.count + 1)))
            }
        }
        return nil
    }
}

extension NSColor {
    /// The color lifted toward white in dark mode and deepened in light mode, so it reads as text or a glyph
    /// on the panel and on its own faint tint.
    var readable: NSColor {
        NSColor(name: nil) { appearance in
            var out = self
            appearance.performAsCurrentDrawingAppearance {
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                out = self.blended(withFraction: dark ? 0.38 : 0.2, of: dark ? .white : .black) ?? self
            }
            return out
        }
    }
}

/// The pill a prefix turns into: tinted capsule, label only (the mode icon beside it carries the symbol).
final class ChipView: NSView {
    private let label = NSTextField(labelWithString: "")
    private var color = NSColor.systemBlue

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    // Here rather than in configure: the tint resolves against the current (light/dark) appearance.
    override func updateLayer() {
        layer?.backgroundColor = color.withAlphaComponent(0.18).cgColor
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height / 2
    }

    func configure(_ prefix: QueryPrefix) {
        color = prefix.color
        label.stringValue = prefix.label
        label.textColor = prefix.color.readable
        needsDisplay = true
    }

    /// A short slide-and-fade from where the typed prefix was, so the swap reads as a transformation.
    func animateIn() {
        guard let layer else { return }
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = CATransform3DMakeTranslation(-6, 0, 0)
        slide.toValue = CATransform3DIdentity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [slide, fade]
        group.duration = 0.16
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "in")
    }
}
