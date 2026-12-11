import AppKit

enum KeyHints {
    private static let keyCharacters = Set("⌘⇧⌥⌃↩⇥⎋↑↓←→⌫0123456789")
    static let defaultSize: CGFloat = 12.5
    private static let partSeparator = " · "
    private static let partGap = "   "
    private static let capFontShrink: CGFloat = 1.5
    private static let capVerticalPadding: CGFloat = 4
    private static let capHorizontalPadding: CGFloat = 10
    private static let capCornerRadius: CGFloat = 4.5
    private static let capFillAlpha: CGFloat = 0.08
    private static let capStrokeAlpha: CGFloat = 0.12
    private static let hairline: CGFloat = 0.5

    static func attributed(_ hint: String, size: CGFloat = defaultSize) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let label: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.secondaryLabelColor]
        for (i, part) in hint.components(separatedBy: partSeparator).enumerated() where !part.isEmpty {
            if i > 0 { out.append(NSAttributedString(string: partGap, attributes: label)) }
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
        let font = NSFont.systemFont(ofSize: size - capFontShrink, weight: .medium)
        let height = ceil(size + capVerticalPadding)
        // Centers the ink, not the line box: ↩ sits high and ⎋ low.
        let measure = CTLineCreateWithAttributedString(NSAttributedString(string: keys, attributes: [.font: font]))
        let ink = CTLineGetBoundsWithOptions(measure, .useGlyphPathBounds)
        let capSize = NSSize(width: max(ceil(ink.width) + capHorizontalPadding, height), height: height)
        // Drawn at display time so the colors follow the appearance.
        let image = NSImage(size: capSize, flipped: false) { rect in
            let cap = NSBezierPath(roundedRect: rect.insetBy(dx: hairline, dy: hairline), xRadius: capCornerRadius, yRadius: capCornerRadius)
            NSColor.labelColor.withAlphaComponent(capFillAlpha).setFill()
            cap.fill()
            NSColor.labelColor.withAlphaComponent(capStrokeAlpha).setStroke()
            cap.lineWidth = hairline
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
        // Centered on the label's capitals: every action starts with one.
        attachment.bounds = NSRect(x: 0, y: (NSFont.systemFont(ofSize: size).capHeight - height) / 2,
                                   width: capSize.width, height: capSize.height)
        return NSAttributedString(attachment: attachment)
    }
}
