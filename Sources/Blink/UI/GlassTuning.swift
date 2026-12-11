import AppKit
import ObjectiveC

// Spotlight's private glass filter values, read from its layer tree on macOS 27. AppKit rewrites the filter on
// every size or appearance change, so the values are patched inside those setters; later would flash for a frame.
enum GlassTuning {
    static let markerKey = "blinkGlass"

    // Set when glass is written on a layer not yet under the card, so only that layout walks the tree.
    static var needsRetune = true

    static let install: Void = {
        if let m1 = class_getInstanceMethod(CALayer.self, #selector(setter: CALayer.filters)),
           let m2 = class_getInstanceMethod(CALayer.self, #selector(CALayer.blink_setFilters(_:))) {
            method_exchangeImplementations(m1, m2)
        }
        pin("CASDFElementLayer", "setGradientOvalization:", to: ovalization)
        pin("CABackdropLayer", "setMarginWidth:", to: backdropMargin)
    }()

    private static let ovalization = 0.5
    // How far past its edge the glass samples the background; the bleed needs it.
    private static let backdropMargin = 70.455

    private static let look: [String: Double] = [
        "inputInnerRefractionHeight": 20, "inputInnerRefractionAmount": -60,
        "inputOuterRefractionHeight": 40.26, "inputOuterRefractionAmount": 50.325,
        "inputBleedOpacity": 0.8, "inputBleedAmount": 70.455, "inputBleedHeight": 70.455, "inputBleedBlurRadius": 70.455,
        "inputBlurDistance0": -100.65, "inputBlurOpacity0": 0.8, "inputBlurOpacity1": 0.4,
        "inputShadowOpacity": 0, "inputShadowRadius": 0, "inputRingShadowOpacity": 0,
    ]
    // The dark luma cap gives the flat grey over bright content.
    private static let darkLook: [String: Double] = ["inputFaceColorMatrixMaxLuma": 0.45, "inputFaceColorMatrixMaxLumaSDR": 0.45]
    private static let lightLook: [String: Double] = ["inputFaceColorMatrixWhite": 0.96, "inputClamp": 1]

    private static func pin(_ className: String, _ selector: String, to value: Double) {
        let sel = NSSelectorFromString(selector)
        guard let cls = NSClassFromString(className), let method = class_getInstanceMethod(cls, sel) else { return }
        typealias Setter = @convention(c) (CALayer, Selector, Double) -> Void
        let original = unsafeBitCast(method_getImplementation(method), to: Setter.self)
        let tuned: @convention(block) (CALayer, Double) -> Void = { layer, v in
            if isTuned(layer) { return original(layer, sel, value) }
            needsRetune = true
            original(layer, sel, v)
        }
        method_setImplementation(method, imp_implementationWithBlock(tuned))
    }

    private static let sdfClass: AnyClass? = NSClassFromString("CASDFElementLayer")
    private static let backdropClass: AnyClass? = NSClassFromString("CABackdropLayer")

    static func retune(_ layer: CALayer) {
        if layer.filters?.contains(where: needsTuning) == true { layer.filters = layer.filters }
        if let sdfClass, layer.isMember(of: sdfClass), layer.value(forKey: "gradientOvalization") as? Double != ovalization {
            layer.setValue(ovalization, forKey: "gradientOvalization")
        } else if let backdropClass, layer.isMember(of: backdropClass),
                  layer.value(forKey: "marginWidth") as? Double != backdropMargin {
            layer.setValue(backdropMargin, forKey: "marginWidth")
        }
        layer.sublayers?.forEach(retune)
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

    fileprivate static func isGlass(_ filter: Any) -> Bool {
        (filter as? NSObject)?.value(forKey: "name") as? String == "glassBackground"
    }

    // Setting an input the filter doesn't have throws.
    private static func input(_ filter: NSObject, _ key: String) -> Double? {
        guard (filter.value(forKey: "inputKeys") as? [String])?.contains(key) == true else { return nil }
        return filter.value(forKey: key) as? Double
    }

    private static func needsTuning(_ filter: Any) -> Bool {
        guard isGlass(filter), let f = filter as? NSObject else { return false }
        return input(f, "inputBleedOpacity").map { $0 != look["inputBleedOpacity"] } ?? false
    }
}

extension CALayer {
    // Swapped with setFilters:, so calling itself runs the original.
    @objc fileprivate func blink_setFilters(_ filters: [Any]?) {
        guard let filters else { return blink_setFilters(filters) }
        if GlassTuning.isTuned(self) { return blink_setFilters(GlassTuning.tuned(filters)) }
        if filters.contains(where: GlassTuning.isGlass) { GlassTuning.needsRetune = true }
        blink_setFilters(filters)
    }
}
