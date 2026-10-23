import AppKit

/// Panel content: the card plus a transparent margin that leaves room for its shadow and for the
/// spring overshoot on appear. The shadow lives in this view (not the window shadow) so it scales and
/// fades together with the card during the show/hide animations.
final class CardShell: NSView {
    static let margin: CGFloat = 64

    let card: NSView
    /// The card's text and icons. Blur goes here only: a filter on the glass itself makes it
    /// render lighter, which flashed when the filter came off.
    private let content: NSView
    private let radius: CGFloat
    private let shadowView = NSView()
    /// Its own layer: AppKit resets the shadow properties of a view's backing layer.
    private let shadowLayer = CALayer()
    private let shadowMask = CAShapeLayer()
    private var generation = 0
    /// The running entrance squish, kept so it can be re-fitted if the card resizes mid-way.
    private var squish: Squish?

    init(card: NSView, content: NSView, radius: CGFloat) {
        self.card = card
        self.content = content
        self.radius = radius
        super.init(frame: .zero)
        wantsLayer = true
        // Spotlight's shadow: dark right under the card, little above. The card's own area is cut out,
        // or the glass would pick up the shadow beneath it and turn darker.
        shadowView.wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = 0.7
        shadowLayer.shadowRadius = 20
        shadowLayer.shadowOffset = CGSize(width: 0, height: -20)
        shadowMask.fillRule = .evenOdd
        shadowLayer.mask = shadowMask
        shadowView.layer?.addSublayer(shadowLayer)
        addSubview(shadowView)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        let m = Self.margin
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: m),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -m),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: m),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -m),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true) // follow resizes at once
        shadowView.frame = bounds
        shadowLayer.frame = bounds
        let cardPath = CGPath(roundedRect: card.frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // An explicit path keeps the shadow cheap (no offscreen pass over the glass).
        shadowLayer.shadowPath = cardPath
        let outside = CGMutablePath()
        outside.addRect(bounds)
        outside.addPath(cardPath)
        shadowMask.frame = bounds
        shadowMask.path = outside
        CATransaction.commit()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Scale about the card's center (AppKit-backed layers are anchored at their bottom-left).
    private func scaled(x: CGFloat, y: CGFloat) -> CATransform3D {
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y, 0)
        t = CATransform3DScale(t, x, y, 1)
        return CATransform3DTranslate(t, -c.x, -c.y, 0)
    }

    /// Spotlight-style entrance: no zoom — the card squishes in horizontally from slightly wide,
    /// overshoots a touch and pushes back, while the height takes a springy "impact" as it lands.
    func animateIn() {
        generation += 1
        squish = nil
        guard let layer else { return }
        layer.removeAllAnimations()
        content.layer?.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, current = generation] in
            guard let self, self.generation == current else { return }
            self.content.contentFilters = [] // a zero-radius blur still costs an offscreen pass
        }
        add(fade(from: 0, to: 1, duration: 0.15, timing: .easeOut), to: layer)
        if !reduceMotion {
            addBlur(from: 8, to: 0, duration: 0.18, timing: .easeOut)
            squish = Squish(start: layerTime, cardHeight: cardHeight)
            addSquish(elapsed: 0)
        }
        CATransaction.commit()
    }

    private var layerTime: CFTimeInterval { layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime() }

    private var cardHeight: CGFloat { bounds.height - 2 * Self.margin }

    /// Adds the squish keyframes from `elapsed` to the end, fitted to the current card size.
    private func addSquish(elapsed: Double) {
        guard let squish, let layer else { return }
        let remaining = squish.duration - elapsed
        guard remaining > 0.01, cardHeight > 0 else { self.squish = nil; return }
        // Keep the impact the same size in points as on the card it started on, so results
        // arriving mid-animation don't turn it into a big vertical lurch.
        let depthScale = squish.cardHeight / cardHeight
        let frames = max(Int(remaining * 120), 1)
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...frames).map { i in
            let t = elapsed + remaining * Double(i) / Double(frames)
            return NSValue(caTransform3D: scaled(x: squish.x(t), y: squish.y(t, depthScale: depthScale)))
        }
        animation.duration = remaining
        add(animation, to: layer) // replaces any previous squish (same key)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldHeight = frame.height
        super.setFrameSize(newSize)
        // The keyframes bake in the old center; re-fit the rest of the squish to the new size.
        if newSize.height != oldHeight, let squish {
            addSquish(elapsed: layerTime - squish.start)
        }
    }

    /// Squishes out horizontally (height untouched) while fading and blurring; `completion` runs
    /// unless `animateIn` interrupts it.
    func animateOut(completion: @escaping () -> Void) {
        generation += 1
        squish = nil
        guard let layer else { completion(); return }
        layer.removeAllAnimations()
        content.layer?.removeAllAnimations()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, current = generation] in
            guard let self, self.generation == current else { return }
            self.layer?.removeAllAnimations()
            self.content.layer?.removeAllAnimations()
            self.content.contentFilters = []
            completion()
        }
        let duration = 0.14
        add(fade(from: 1, to: 0, duration: duration, timing: .easeIn), to: layer, holding: true)
        if !reduceMotion {
            addBlur(from: 0, to: 8, duration: duration, timing: .easeIn, holding: true)
            let squish = CABasicAnimation(keyPath: "transform")
            squish.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
            squish.toValue = NSValue(caTransform3D: scaled(x: 1.1, y: 1))
            squish.duration = duration
            squish.timingFunction = CAMediaTimingFunction(name: .easeOut)
            add(squish, to: layer, holding: true)
        }
        CATransaction.commit()
    }

    private func add(_ animation: CAAnimation, to layer: CALayer, holding: Bool = false) {
        if holding { // keep the end state until the window is ordered out
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        layer.add(animation, forKey: (animation as? CAPropertyAnimation)?.keyPath)
    }

    private func fade(from: Float, to: Float, duration: Double, timing: CAMediaTimingFunctionName) -> CAAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        return a
    }

    private func addBlur(from: CGFloat, to: CGFloat, duration: Double, timing: CAMediaTimingFunctionName,
                         holding: Bool = false) {
        content.wantsLayer = true
        content.layerUsesCoreImageFilters = true
        let filter = CIFilter(name: "CIGaussianBlur")!
        filter.name = "blur"
        filter.setValue(to, forKey: kCIInputRadiusKey)
        content.contentFilters = [filter]
        guard let layer = content.layer else { return }
        let a = CABasicAnimation(keyPath: "filters.blur.inputRadius")
        a.fromValue = from
        a.toValue = to
        a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: timing)
        add(a, to: layer, holding: holding)
    }
}

/// Entrance motion: the width springs in from 112%, dipping just under 100% before settling; the
/// height is untouched until the width first lands, then dips and springs back past 100%.
private struct Squish {
    let start: CFTimeInterval
    let cardHeight: CGFloat

    private let width = Spring(from: 1.12, stiffness: 360, damping: 18.6) // ζ ≈ 0.49
    private let impactStart = 0.11, impactDepth = 0.05, impactDecay = 8.6, impactFrequency = 28.6

    var duration: Double {
        max(width.settlingTime, impactStart + log(impactDepth / 0.001) / impactDecay)
    }

    func x(_ t: Double) -> Double { width.value(at: t) }

    func y(_ t: Double, depthScale: Double) -> Double {
        guard t > impactStart else { return 1 }
        let dt = t - impactStart
        return 1 - impactDepth * depthScale * exp(-impactDecay * dt) * sin(impactFrequency * dt)
    }
}

/// Damped spring from `from` to 1 with zero initial velocity (mass 1), sampled for keyframes.
private struct Spring {
    let from: Double
    let stiffness: Double
    let damping: Double

    private var omega: Double { stiffness.squareRoot() }
    private var zeta: Double { damping / (2 * omega) }

    func value(at t: Double) -> Double {
        let wd = omega * (1 - zeta * zeta).squareRoot()
        let envelope = exp(-zeta * omega * t)
        return 1 + (from - 1) * envelope * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }

    /// Time until the remaining motion is under 0.1% of the card size.
    var settlingTime: Double { log(abs(from - 1) / 0.001) / (zeta * omega) }
}
