import AppKit
import ObjectiveC

/// Spotlight's glass, which NSGlassEffectView doesn't offer: refraction on (the background bends, more
/// toward the ends), lighter blur, and the large-glass tone at every size. These are private Core Animation
/// filter values; inputs a system doesn't have are skipped, so there it falls back to the stock glass.
///
/// AppKit rewrites the glass filter whenever the size, key state or appearance changes, so the values are
/// patched inside those setters, in the same transaction. Patching later would flash the stock look for a
/// frame. The key-window state is pinned to the non-key one too: AppKit switches it a moment after the
/// panel becomes key and again as it fades out, which showed as a change of background mid-animation.
/// Only layers under a card marked with `markerKey` are touched.
enum GlassTuning {
    static let markerKey = "blinkGlass"

    static let install: Void = {
        if let m1 = class_getInstanceMethod(CALayer.self, #selector(setter: CALayer.filters)),
           let m2 = class_getInstanceMethod(CALayer.self, #selector(CALayer.blink_setFilters(_:))) {
            method_exchangeImplementations(m1, m2)
        }
        let sel = NSSelectorFromString("setGradientOvalization:")
        if let cls = NSClassFromString("CASDFElementLayer"), let method = class_getInstanceMethod(cls, sel) {
            typealias Setter = @convention(c) (CALayer, Selector, Double) -> Void
            let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
            let tuned: @convention(block) (CALayer, Double) -> Void = { layer, value in
                original(layer, sel, isTuned(layer) ? ovalization : value)
            }
            method_setImplementation(method, imp_implementationWithBlock(tuned))
        }
    }()

    /// How elliptical the refraction direction is: 0 bends only at the rim, 0.5 gives Spotlight's arcs.
    private static let ovalization = 0.5

    private static let look: [String: Double] = [
        "inputRefractionOpacity": 1, "inputInnerRefractionHeight": 29, "inputBlurRadius": 3,
        "inputBlurOpacity0": 0.8, "inputBlurOpacity1": 0.8,
        // The bar's values at every size: from panel size on, AppKit adds a heavily blurred color wash
        // and a stronger edge lens, so typing the first letter flattened the background behind the field.
        "inputBleedOpacity": 0, "inputInnerRefractionAmount": -29,
        // What the key-window state changes, at the non-key settings (same in light and dark).
        "inputOuterRefractionAmount": 0, "inputOuterRefractionHeight": 0,
        "inputBlurOpacity2": 1, "inputBlurDistance0": 0, "inputBlurDistance1": 0,
        "inputShadowOpacity": 0, "inputShadowRadius": 0, "inputRingShadowOpacity": 0,
        "inputKeyFillHighlightSpread": 2.094395102393195, "inputKeyFillHighlightSpreadSDR": 2.094395102393195,
        "inputKeyFillHighlightAmount": 0.5, "inputKeyFillHighlightColorBias": -0.1875,
        "inputSDRGradientDistance0": 1, "inputSDRGradientDistance1": 1,
    ]
    /// Dark caps the luma, which gives the flat grey over bright content; light has no cap (1).
    private static let darkLook: [String: Double] = [
        "inputFaceColorMatrixMaxLuma": 0.45, "inputFaceColorMatrixMaxLumaSDR": 0.45, "inputFaceColorMatrixBlack": 0.08,
    ]
    private static let lightLook: [String: Double] = ["inputFaceColorMatrixWhite": 0.96, "inputClamp": 1]

    /// Catches values AppKit set before the card was in the layer tree.
    static func retune(_ root: CALayer) {
        for layer in sublayers(of: root) {
            if layer.filters?.contains(where: needsTuning) == true { layer.filters = layer.filters }
            if isHighlight(layer) { layer.isHidden = true }
            if NSStringFromClass(type(of: layer)) == "CASDFElementLayer",
               layer.value(forKey: "gradientOvalization") as? Double != ovalization {
                layer.setValue(ovalization, forKey: "gradientOvalization")
            }
        }
    }

    static func isTuned(_ layer: CALayer) -> Bool {
        var current: CALayer? = layer
        while let l = current {
            if l.value(forKey: markerKey) as? Bool == true { return true }
            current = l.superlayer
        }
        return false
    }

    static func tuned(_ filters: [Any]) -> [Any] {
        filters.map { filter in
            guard isGlass(filter), let copy = (filter as? NSObject)?.copy() as? NSObject else { return filter }
            let dark = (input(copy, "inputFaceColorMatrixMaxLuma") ?? 1) < 1
            for (key, value) in look.merging(dark ? darkLook : lightLook, uniquingKeysWith: { a, _ in a })
            where input(copy, key) != nil {
                copy.setValue(value, forKey: key)
            }
            return copy
        }
    }

    /// The layer the key-window state shows over the glass, next to the backdrop (its opacity is set out of
    /// reach of the setters, so it's hidden instead). The glass tint has a similar layer, nested deeper.
    static func isHighlight(_ layer: CALayer) -> Bool {
        NSStringFromClass(type(of: layer)) == "CASDFLayer"
            && layer.filters?.contains { name($0) == "vibrantColorMatrix" } == true
            && layer.superlayer?.sublayers?.contains { NSStringFromClass(type(of: $0)) == "CABackdropLayer" } == true
    }

    private static func name(_ filter: Any) -> String? {
        (filter as? NSObject)?.value(forKey: "name") as? String
    }

    private static func isGlass(_ filter: Any) -> Bool { name(filter) == "glassBackground" }

    /// A filter input's value, or nil if the filter has no such input (setting one would throw).
    private static func input(_ filter: NSObject, _ key: String) -> Double? {
        guard (filter.value(forKey: "inputKeys") as? [String])?.contains(key) == true else { return nil }
        return filter.value(forKey: key) as? Double
    }

    private static func needsTuning(_ filter: Any) -> Bool {
        guard isGlass(filter), let f = filter as? NSObject else { return false }
        return input(f, "inputRefractionOpacity") ?? 1 != 1
    }

    private static func sublayers(of layer: CALayer) -> [CALayer] {
        [layer] + (layer.sublayers ?? []).flatMap(sublayers)
    }
}

extension CALayer {
    /// Swapped with `setFilters:` (so calling it here runs the original).
    @objc fileprivate func blink_setFilters(_ filters: [Any]?) {
        guard let filters, GlassTuning.isTuned(self) else { return blink_setFilters(filters) }
        blink_setFilters(GlassTuning.tuned(filters))
        if GlassTuning.isHighlight(self) { isHidden = true }
    }
}
