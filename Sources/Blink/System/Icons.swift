import AppKit

/// Icon loading with caching. File icons come from NSWorkspace (fast after first hit);
/// symbol tiles are SF Symbols on a colored rounded square so they sit nicely next to app icons.
/// Everything is cached as a single bitmap at the display's pixel size: a workspace icon keeps
/// every size from 16 to 1024 px alive, and a drawing-handler image keeps its vector glyph data.
enum Icons {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 400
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

    /// Baked bitmaps don't follow appearance changes (system colors, dark app icons), so cache per mode.
    private static var appearanceKey: String {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
    }

    /// Draws `image` once into a bitmap of exactly `size` points at the highest screen scale.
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
        // Secondary layer (e.g. the disc behind a checkmark) is faint so cut-out glyphs stay visible.
        let config = NSImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
            .applying(.init(paletteColors: [.white, .white.withAlphaComponent(0.3)]))
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let img = NSImage(size: size, flipped: false) { rect in
            // The size of an app icon's artwork within the same canvas.
            let tile = rect.insetBy(dx: 4.5, dy: 4.5)
            let path = NSBezierPath(roundedRect: tile, xRadius: 8, yRadius: 8)
            NSGradient(starting: color.blended(withFraction: 0.25, of: .white) ?? color, ending: color)?
                .draw(in: path, angle: -90)
            if let glyph {
                let g = glyph.size
                glyph.draw(in: NSRect(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2,
                                      width: g.width, height: g.height))
            }
            return true
        }
        let bitmap = rasterize(img)
        cache.setObject(bitmap, forKey: key)
        return bitmap
    }
}
