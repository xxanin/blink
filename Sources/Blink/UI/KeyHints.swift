import AppKit

/// Shortcut hints the way macOS shows keys: each key combo in a small rounded keycap, then its action.
/// Input is "↩ Copy · ⇧↩ Replace · ⎋ Back"; a part without keys ("Copy") is just text.
enum KeyHints {
    private static let keyCharacters = Set("⌘⇧⌥⌃↩⇥⎋↑↓←→⌫0123456789")

    static func attributed(_ hint: String, size: CGFloat = 12.5) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.secondaryLabelColor]
        for (i, part) in hint.components(separatedBy: " · ").enumerated() where !part.isEmpty {
            if i > 0 { out.append(NSAttributedString(string: "   ", attributes: label)) }
            let words = part.split(separator: " ", maxSplits: 1).map(String.init)
            if let keys = words.first, isKeys(keys) {
                out.append(keycap(keys, size: size))
                if words.count > 1 { out.append(NSAttributedString(string: " " + words[1], attributes: label)) }
            } else {
                out.append(NSAttributedString(string: part, attributes: label))
            }
        }
        return out
    }

    private static func isKeys(_ s: String) -> Bool {
        s.first.map { "⌘⇧⌥⌃↩⇥⎋↑↓←→⌫".contains($0) } == true && s.allSatisfy(keyCharacters.contains)
    }

    private static func keycap(_ keys: String, size: CGFloat) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: size - 1.5, weight: .medium)
        let height = ceil(size + 4)
        // Center the glyphs' ink, not their line box: ↩ sits high in the line and ⎋ low.
        let measure = CTLineCreateWithAttributedString(NSAttributedString(string: keys, attributes: [.font: font]))
        let ink = CTLineGetBoundsWithOptions(measure, .useGlyphPathBounds)
        let capSize = NSSize(width: max(ceil(ink.width) + 10, height), height: height)
        // Drawn at display time, so the colors follow the appearance.
        let image = NSImage(size: capSize, flipped: false) { rect in
            let cap = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4.5, yRadius: 4.5)
            NSColor.labelColor.withAlphaComponent(0.08).setFill()
            cap.fill()
            NSColor.labelColor.withAlphaComponent(0.12).setStroke()
            cap.lineWidth = 0.5
            cap.stroke()
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: keys, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor,
            ]))
            ctx.textPosition = CGPoint(x: (rect.width - ink.width) / 2 - ink.minX, y: (rect.height - ink.height) / 2 - ink.minY)
            CTLineDraw(line, ctx)
            return true
        }
        let attachment = NSTextAttachment()
        attachment.image = image
        // Center the cap on the label's capitals: every action starts with one ("Open", "Copy").
        attachment.bounds = NSRect(x: 0, y: (NSFont.systemFont(ofSize: size).capHeight - height) / 2,
                                   width: capSize.width, height: capSize.height)
        return NSAttributedString(attachment: attachment)
    }
}
