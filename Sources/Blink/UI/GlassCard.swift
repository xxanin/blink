import AppKit

/// Liquid Glass background tuned to look like Spotlight's (see GlassTuning). The outline and shadow
/// come from the window (see LauncherPanel).
@available(macOS 26.0, *)
final class GlassCard: NSView {
    private let glass: NSGlassEffectView

    init(content: NSView, cornerRadius: CGFloat) {
        _ = GlassTuning.install
        glass = NSGlassEffectView()
        super.init(frame: .zero)
        wantsLayer = true
        layer?.setValue(true, forKey: GlassTuning.markerKey)

        glass.cornerRadius = cornerRadius
        // Content stays inside the glass (for its vibrancy) but is laid out against the card.
        let holder = NSView()
        glass.contentView = holder
        content.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(content)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        NSLayoutConstraint.activate([glass, content].flatMap { v in [
            v.topAnchor.constraint(equalTo: topAnchor),
            v.bottomAnchor.constraint(equalTo: bottomAnchor),
            v.leadingAnchor.constraint(equalTo: leadingAnchor),
            v.trailingAnchor.constraint(equalTo: trailingAnchor),
        ] })
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if GlassTuning.needsRetune, let layer {
            GlassTuning.needsRetune = false
            GlassTuning.retune(layer)
        }
    }

    /// In dark, content takes the vibrant colors Spotlight uses (opaque greys meant to be added onto the glass,
    /// see BlendedLabel); light keeps the regular ones until Spotlight's light look is measured.
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateContentAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateContentAppearance()
    }

    private func updateContentAppearance() {
        GlassTuning.needsRetune = true
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        glass.contentView?.appearance = dark ? NSAppearance(named: .vibrantDark) : nil
    }
}
