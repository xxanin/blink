import AppKit

// Icons are cached as one bitmap at the display's pixel size: a workspace icon keeps every size from 16 to
// 1024 px alive, and a drawing-handler image keeps its vector glyph data.
enum Icons {
    private static let cacheLimit = 400
    private static let glyphPointSize: CGFloat = 19
    private static let secondaryGlyphAlpha: CGFloat = 0.3
    private static let tileInset: CGFloat = 4.5
    private static let tileCornerRadius: CGFloat = 8
    private static let tileHighlight: CGFloat = 0.25

    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = cacheLimit
        return c
    }()
    static let size = NSSize(width: 44, height: 44)

    static func file(_ path: String) -> NSImage {
        let key = "\(appearanceKey):\(path)" as NSString
        if let img = cache.object(forKey: key) { return img }
        let img = rasterize(NSWorkspace.shared.icon(forFile: path))
        cache.setObject(img, forKey: key)
        return img
    }

    // Baked bitmaps don't follow appearance changes (system colors, dark app icons), so cache per mode.
    private static var appearanceKey: String {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
    }

    private static func rasterize(_ image: NSImage) -> NSImage {
        let scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        let px = Int(size.width * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return image }
        rep.size = size // before creating the context, so it draws in points
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        }
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
    }

    static func tile(_ symbol: String, _ color: NSColor) -> NSImage {
        let key = "tile:\(appearanceKey):\(symbol):\(color.description)" as NSString
        if let img = cache.object(forKey: key) { return img }
        // The secondary layer (the disc behind a checkmark) is faint so cut-out glyphs stay visible.
        let config = NSImage.SymbolConfiguration(pointSize: glyphPointSize, weight: .semibold)
            .applying(.init(paletteColors: [.white, .white.withAlphaComponent(secondaryGlyphAlpha)]))
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let img = NSImage(size: size, flipped: false) { rect in
            let tile = rect.insetBy(dx: tileInset, dy: tileInset)
            let path = NSBezierPath(roundedRect: tile, xRadius: tileCornerRadius, yRadius: tileCornerRadius)
            NSGradient(starting: color.blended(withFraction: tileHighlight, of: .white) ?? color, ending: color)?
                .draw(in: path, angle: -90)
            if let glyph {
                let glyphSize = glyph.size
                glyph.draw(in: NSRect(x: rect.midX - glyphSize.width / 2, y: rect.midY - glyphSize.height / 2,
                                      width: glyphSize.width, height: glyphSize.height))
            }
            return true
        }
        let bitmap = rasterize(img)
        cache.setObject(bitmap, forKey: key)
        return bitmap
    }
}
