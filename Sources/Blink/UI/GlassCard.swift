import AppKit

/// Liquid Glass background that looks the same at every card height.
///
/// System glass gets clearer the smaller it is, so the bare search bar looked far more
/// see-through than the panel with results (Spotlight doesn't have this problem). The glass here
/// is always at least `minimumGlassHeight` tall and clipped to the card, so it always renders at
/// the frosting the full results panel gets.
@available(macOS 26.0, *)
final class GlassCard: NSView {
    static let minimumGlassHeight: CGFloat = 460

    init(content: NSView, cornerRadius: CGFloat) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        let glass = NSGlassEffectView()
        glass.cornerRadius = cornerRadius
        // Content stays inside the glass (for its vibrancy) but is laid out against the card.
        let holder = NSView()
        glass.contentView = holder
        content.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(content)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        let rim = RimLight(radius: cornerRadius)
        rim.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rim)

        let fit = glass.heightAnchor.constraint(equalTo: heightAnchor)
        fit.priority = .defaultLow
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.heightAnchor.constraint(greaterThanOrEqualTo: heightAnchor),
            glass.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumGlassHeight),
            fit,
            content.topAnchor.constraint(equalTo: topAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            rim.topAnchor.constraint(equalTo: topAnchor),
            rim.bottomAnchor.constraint(equalTo: bottomAnchor),
            rim.leadingAnchor.constraint(equalTo: leadingAnchor),
            rim.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// Spotlight-style lit edge: a thin stroke that catches the light along the top and bottom and
/// dims toward the rounded ends, which lifts the card off dark wallpapers.
private final class RimLight: NSView {
    private let gradient = CAGradientLayer()
    private let stroke = CAShapeLayer()
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        gradient.locations = [0, 0.12, 0.88, 1]
        stroke.fillColor = nil
        stroke.strokeColor = NSColor.black.cgColor
        stroke.lineWidth = 1
        gradient.mask = stroke
        layer?.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        stroke.frame = bounds
        stroke.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                             cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let (edge, middle): (CGFloat, CGFloat) = dark ? (0.1, 0.25) : (0.45, 0.78)
        gradient.colors = [edge, middle, middle, edge].map { NSColor.white.withAlphaComponent($0).cgColor }
    }
}
