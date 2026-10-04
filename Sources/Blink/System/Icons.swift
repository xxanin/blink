import AppKit

/// Icon loading with caching. File icons come from NSWorkspace (fast after first hit);
/// symbol tiles are SF Symbols on a colored rounded square so they sit nicely next to app icons.
enum Icons {
    private static let cache = NSCache<NSString, NSImage>()
    static let size = NSSize(width: 32, height: 32)

    static func file(_ path: String) -> NSImage {
        if let img = cache.object(forKey: path as NSString) { return img }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = size
        cache.setObject(img, forKey: path as NSString)
        return img
    }

    static func tile(_ symbol: String, _ color: NSColor) -> NSImage {
        let key = "tile:\(symbol):\(color.description)" as NSString
        if let img = cache.object(forKey: key) { return img }
        // Secondary layer (e.g. the disc behind a checkmark) is faint so cut-out glyphs stay visible.
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(.init(paletteColors: [.white, .white.withAlphaComponent(0.3)]))
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        let img = NSImage(size: size, flipped: false) { rect in
            let tile = rect.insetBy(dx: 2, dy: 2)
            let path = NSBezierPath(roundedRect: tile, xRadius: 7, yRadius: 7)
            NSGradient(starting: color.blended(withFraction: 0.25, of: .white) ?? color, ending: color)?
                .draw(in: path, angle: -90)
            if let glyph {
                let g = glyph.size
                glyph.draw(in: NSRect(x: rect.midX - g.width / 2, y: rect.midY - g.height / 2,
                                      width: g.width, height: g.height))
            }
            return true
        }
        cache.setObject(img, forKey: key)
        return img
    }
}
