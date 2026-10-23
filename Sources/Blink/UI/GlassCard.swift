import AppKit

/// Liquid Glass background tuned to look like Spotlight's (see GlassTuning).
@available(macOS 26.0, *)
final class GlassCard: NSView {
    init(content: NSView, cornerRadius: CGFloat) {
        _ = GlassTuning.install
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.setValue(true, forKey: GlassTuning.markerKey)

        let glass = NSGlassEffectView()
        glass.cornerRadius = cornerRadius
        // Content stays inside the glass (for its vibrancy) but is laid out against the card.
        let holder = NSView()
        glass.contentView = holder
        content.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(content)
        // Spotlight's glass is a touch lighter than the default on every background. A plain layer rather
        // than the glass tint: the tint's color changes with the key state.
        let veil = NSView()
        veil.wantsLayer = true
        veil.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.04).cgColor
        let edge = Hairline(radius: cornerRadius)
        for v in [glass, veil, edge] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }

        NSLayoutConstraint.activate([glass, veil, edge, content].flatMap { v in [
            v.topAnchor.constraint(equalTo: topAnchor),
            v.bottomAnchor.constraint(equalTo: bottomAnchor),
            v.leadingAnchor.constraint(equalTo: leadingAnchor),
            v.trailingAnchor.constraint(equalTo: trailingAnchor),
        ] })
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        if let layer { GlassTuning.retune(layer) }
    }
}

/// Spotlight-style edge, lit from above: a crisp dark outline, a light line inside it that is brightest
/// along the top, and a soft glow fading down from the top edge.
@available(macOS 26.0, *)
private final class Hairline: NSView {
    private let radius: CGFloat

    init(radius: CGFloat) {
        self.radius = radius
        super.init(frame: .zero)
        layerContentsRedrawPolicy = .duringViewResize
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func rounded(_ inset: CGFloat) -> NSBezierPath {
        NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius - inset, yRadius: radius - inset)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSGraphicsContext.saveGraphicsState()
        rounded(1).setClip()
        NSGradient(colors: [NSColor.white.withAlphaComponent(0.07), NSColor.white.withAlphaComponent(0)])?
            .draw(in: NSRect(x: 0, y: bounds.maxY - 6, width: bounds.width, height: 6), angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        // Light line: brightest along the top, faint on the sides (a gradient clipped to the stroke).
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(cgPath: rounded(1).cgPath.copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .round, miterLimit: 1)).setClip()
        NSGradient(colors: [0.24, 0.1, 0.1, 0.26].map { NSColor.white.withAlphaComponent($0) },
                   atLocations: [0, 0.3, 0.7, 1], colorSpace: .sRGB)?.draw(in: bounds, angle: 90)
        NSGraphicsContext.restoreGraphicsState()

        let outline = rounded(0.25)
        outline.lineWidth = 0.5
        NSColor.black.withAlphaComponent(0.9).setStroke()
        outline.stroke()
    }
}
