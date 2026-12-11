import AppKit

final class CardShell: NSView {
    static let margin: CGFloat = 64
    private static let shadowOpacity: Float = 0.7
    private static let shadowRadius: CGFloat = 20
    private static let shadowDrop: CGFloat = 20
    private static let fadeInDuration = 0.1
    private static let fadeOutDuration = 0.075
    private static let blurRadius: CGFloat = 8
    private static let keyframesPerSecond = 120.0
    private static let minSquishRemaining = 0.01

    let card: NSView
    // Blur goes on the content only: a filter on the glass renders it lighter, which flashed when removed.
    private let content: NSView
    private let radius: CGFloat
    private let shadowView = NSView()
    // Its own layer: AppKit resets the shadow properties of a view's backing layer.
    private let shadowLayer = CALayer()
    private let shadowMask = CAShapeLayer()
    private var generation = 0
    private var blurred: [NSView] = []
    private var squishStart: CFTimeInterval?
    // Spotlight's entrance: width springs in from 109%, dipping just under 100% before settling.
    private static let squish = Spring(from: 1.09, stiffness: 563, damping: 24.8)
    let drawsShadow: Bool

    init(card: NSView, content: NSView, radius: CGFloat, drawsShadow: Bool = true) {
        self.card = card
        self.content = content
        self.radius = radius
        self.drawsShadow = drawsShadow
        super.init(frame: .zero)
        wantsLayer = true
        // The card's area is cut out of the shadow, or the glass would pick it up and turn darker.
        shadowView.isHidden = !drawsShadow
        shadowView.wantsLayer = true
        shadowLayer.shadowColor = NSColor.black.cgColor
        shadowLayer.shadowOpacity = Self.shadowOpacity
        shadowLayer.shadowRadius = Self.shadowRadius
        shadowLayer.shadowOffset = CGSize(width: 0, height: -Self.shadowDrop)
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
        guard drawsShadow else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowView.frame = bounds
        shadowLayer.frame = bounds
        let cardPath = CGPath(roundedRect: card.frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // An explicit path avoids an offscreen pass over the glass.
        shadowLayer.shadowPath = cardPath
        let outside = CGMutablePath()
        outside.addRect(bounds)
        outside.addPath(cardPath)
        shadowMask.frame = bounds
        shadowMask.path = outside
        CATransaction.commit()
    }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    // AppKit-backed layers are anchored at their bottom-left, so scale about the center by hand.
    private func scaled(x: CGFloat) -> CATransform3D {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        var transform = CATransform3DMakeTranslation(center.x, center.y, 0)
        transform = CATransform3DScale(transform, x, 1, 1)
        return CATransform3DTranslate(transform, -center.x, -center.y, 0)
    }

    // The fade is on the window so its shadow fades along.
    func animateIn() {
        generation += 1
        squishStart = nil
        guard let layer else { return }
        layer.removeAllAnimations()
        removeBlur()
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, current = generation] in
            guard let self, self.generation == current else { return }
            // A zero-radius blur still costs an offscreen pass.
            self.removeBlur()
        }
        fadeWindow(to: 1, duration: Self.fadeInDuration, timing: .linear)
        if !reduceMotion {
            addBlur(from: Self.blurRadius, to: 0, duration: Self.fadeInDuration, timing: .linear)
            squishStart = layerTime
            addSquish(elapsed: 0)
        }
        CATransaction.commit()
    }

    private var layerTime: CFTimeInterval { layer?.convertTime(CACurrentMediaTime(), from: nil) ?? CACurrentMediaTime() }

    private func addSquish(elapsed: Double) {
        guard squishStart != nil, let layer else { return }
        let remaining = Self.squish.settlingTime - elapsed
        guard remaining > Self.minSquishRemaining else { squishStart = nil; return }
        let frames = max(Int(remaining * Self.keyframesPerSecond), 1)
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = (0...frames).map { i in
            NSValue(caTransform3D: scaled(x: Self.squish.value(at: elapsed + remaining * Double(i) / Double(frames))))
        }
        animation.duration = remaining
        add(animation, to: layer)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let oldHeight = frame.height
        super.setFrameSize(newSize)
        // The keyframes bake in the old center.
        if newSize.height != oldHeight, let squishStart {
            addSquish(elapsed: layerTime - squishStart)
        }
    }

    func animateOut(completion: @escaping () -> Void) {
        generation += 1
        squishStart = nil
        guard let layer else { completion(); return }
        layer.removeAllAnimations()
        removeBlur()
        let duration = Self.fadeOutDuration
        if !reduceMotion { addBlur(from: 0, to: Self.blurRadius, duration: duration, timing: .easeIn, holding: true) }
        fadeWindow(to: 0, duration: duration, timing: .easeOut) { [weak self, current = generation] in
            guard let self, self.generation == current else { return }
            self.removeBlur()
            completion()
        }
    }

    private func fadeWindow(to alpha: CGFloat, duration: Double, timing: CAMediaTimingFunctionName,
                            completion: (() -> Void)? = nil) {
        guard let window else { completion?(); return }
        if alpha > 0 { window.alphaValue = 0 }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            window.animator().alphaValue = alpha
        }, completionHandler: completion)
    }

    private func add(_ animation: CAAnimation, to layer: CALayer, holding: Bool = false) {
        if holding {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        layer.add(animation, forKey: (animation as? CAPropertyAnimation)?.keyPath)
    }

    // A filter renders a subtree as one group, cutting plus-lighter layers off from the glass (flat grey),
    // so views holding them are split down to those layers, which take the blur themselves.
    private func addBlur(from: CGFloat, to: CGFloat, duration: Double, timing: CAMediaTimingFunctionName,
                         holding: Bool = false) {
        for view in blurTargets(content.subviews) {
            view.wantsLayer = true
            view.layerUsesCoreImageFilters = true
            let filter = CIFilter(name: "CIGaussianBlur")!
            filter.name = "blur"
            filter.setValue(to, forKey: kCIInputRadiusKey)
            view.contentFilters = [filter]
            blurred.append(view)
            guard let layer = view.layer else { continue }
            let animation = CABasicAnimation(keyPath: "filters.blur.inputRadius")
            animation.fromValue = from
            animation.toValue = to
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: timing)
            add(animation, to: layer, holding: holding)
        }
    }

    private func blurTargets(_ views: [NSView]) -> [NSView] {
        views.filter { !$0.isHidden }.flatMap { view in
            view.layer?.compositingFilter == nil && hasBlended(view) ? blurTargets(view.subviews) : [view]
        }
    }

    private func hasBlended(_ view: NSView) -> Bool {
        view.subviews.contains { !$0.isHidden && ($0.layer?.compositingFilter != nil || hasBlended($0)) }
    }

    private func removeBlur() {
        for view in blurred {
            view.layer?.removeAnimation(forKey: "filters.blur.inputRadius")
            view.contentFilters = []
        }
        blurred = []
    }
}

private struct Spring {
    let from: Double
    let stiffness: Double
    let damping: Double

    private static let settledFraction = 0.001

    private var omega: Double { stiffness.squareRoot() }
    private var zeta: Double { damping / (2 * omega) }

    func value(at t: Double) -> Double {
        let dampedOmega = omega * (1 - zeta * zeta).squareRoot()
        let envelope = exp(-zeta * omega * t)
        return 1 + (from - 1) * envelope * (cos(dampedOmega * t) + zeta * omega / dampedOmega * sin(dampedOmega * t))
    }

    var settlingTime: Double { log(abs(from - 1) / Self.settledFraction) / (zeta * omega) }
}
