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
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}
