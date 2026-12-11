import AppKit

enum QueryPrefix: CaseIterable {
    case ask, instruct, kill, files, port, define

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
    private static let darkLift: CGFloat = 0.38
    private static let lightDeepen: CGFloat = 0.2

    var readable: NSColor {
        NSColor(name: nil) { appearance in
            var out = self
            appearance.performAsCurrentDrawingAppearance {
                let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                out = self.blended(withFraction: dark ? Self.darkLift : Self.lightDeepen, of: dark ? .white : .black) ?? self
            }
            return out
        }
    }
}

final class ChipView: NSView {
    private static let fontSize: CGFloat = 15
    private static let height: CGFloat = 28
    private static let padding: CGFloat = 11
    private static let tintAlpha: CGFloat = 0.18
    private static let slideDistance: CGFloat = -6
    private static let animationDuration = 0.16

    private let label = NSTextField(labelWithString: "")
    private var color = NSColor.systemBlue

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerCurve = .continuous
        label.font = .systemFont(ofSize: Self.fontSize, weight: .semibold)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.padding),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.padding),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    // Not in configure: the tint must resolve against the current appearance.
    override func updateLayer() {
        layer?.backgroundColor = color.withAlphaComponent(Self.tintAlpha).cgColor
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

    func animateIn() {
        guard let layer else { return }
        let slide = CABasicAnimation(keyPath: "transform")
        slide.fromValue = CATransform3DMakeTranslation(Self.slideDistance, 0, 0)
        slide.toValue = CATransform3DIdentity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let group = CAAnimationGroup()
        group.animations = [slide, fade]
        group.duration = Self.animationDuration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(group, forKey: "in")
    }
}
