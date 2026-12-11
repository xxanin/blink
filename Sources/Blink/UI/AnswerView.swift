import AppKit
import BlinkCore

/// Shows a streamed model reply below the search field: header, scrollable text, status footer.
final class AnswerView: NSView {
    static let headerHeight: CGFloat = 52
    static let footerHeight: CGFloat = 34
    /// Space between the text and the footer line.
    static let textGap: CGFloat = 14

    /// Keystrokes typed while the text has focus go back to the search field.
    var forwardKey: (NSEvent) -> Void = { _ in }

    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    // TextKit 1, like the measuring in preferredHeight — the two must lay out identically.
    private let textView = AnswerTextView(usingTextLayoutManager: false)
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")

    private(set) var text = ""
    private(set) var isFailed = false
    private var sources: [String] = []
    /// Set once a "fix" finishes: the text is shown as a diff against this.
    private var diffBase: String?
    var statusText: String { status.stringValue }
    var displayedText: String { textView.string }
    private var renderPending = false
    /// Segments before the last one don't change while the text streams in, so they stay in the text storage
    /// as rendered and only what follows them is rendered again.
    private var settled: [AnswerText.Segment] = []
    private var settledLength = 0
    /// Follow the end of the text while it streams in; finished text stays where it is.
    private var streaming = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - State

    func start(_ request: AIRequest, model: String) {
        icon.image = request.icon
        if let parent = request.parentTitle {
            title.attributedStringValue = Self.breadcrumb(parent, request.title)
        } else {
            title.stringValue = request.title
        }
        text = ""
        sources = []
        diffBase = nil
        isFailed = false
        streaming = true
        render()
        spinner.isHidden = false
        spinner.startAnimation(nil)
        status.stringValue = "Waiting for \(model)…"
        status.textColor = .tertiaryLabelColor
        setHint("⎋ Back")
    }

    func append(_ chunk: String) {
        if text.isEmpty { status.stringValue = "Generating…" }
        text += chunk
        // Coalesce bursts of tokens into one layout pass per run-loop turn.
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderPending = false
            self.render()
            if self.streaming { self.textView.scrollToEndOfDocument(nil) }
        }
    }

    /// Progress while the reply hasn't started (e.g. "Reading Wikipedia: …").
    func setStatus(_ text: String) {
        status.stringValue = text
    }

    func setHint(_ text: String) {
        hint.attributedStringValue = KeyHints.attributed(text)
    }

    /// - Parameters:
    ///   - sources: Wikipedia articles the answer was based on, listed (and linked) under it.
    ///   - note: extra footer text, e.g. when the answer came from the history.
    func finish(model: String, seconds: Double, request: AIRequest, sources: [String] = [], note: String? = nil) {
        self.sources = sources
        diffBase = request.diffBase
        streaming = false
        render()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        status.stringValue = [model, String(format: "%.1f s", seconds), note].compactMap { $0 }.joined(separator: " · ")
        setHint(Self.hints(for: request, text: text))
    }

    /// The footer's keyboard hints, e.g. "↩ Replace · ⇧↩ Copy · ⇥ Follow up · ⎋ Back".
    static func hints(for request: AIRequest, text: String) -> String {
        let copy = !request.rawCopy && AnswerText.hasSingleCodeBlock(text) ? "Copy Code" : "Copy"
        let parts: [String?] = text.isEmpty ? ["⎋ Back"] : [
            request.replaces != nil ? "↩ Replace" : "↩ \(copy)",
            request.replaces != nil ? "⇧↩ \(copy)" : nil,
            request.allowsFollowUp ? "⇥ Follow up" : nil,
            request.question != nil ? "⇧↩ \(Settings.searchEngine.name)" : nil,
            "⎋ Back",
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// ⌘1, ⌘2… open the listed sources.
    func sourceURL(_ index: Int) -> URL? {
        sources.indices.contains(index) ? Wikipedia.url(for: sources[index]) : nil
    }

    func fail(_ message: String) {
        isFailed = true
        streaming = false
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        status.stringValue = "Failed"
        status.textColor = .systemRed
        setHint("⎋ Back")
        let attr = NSMutableAttributedString(string: text.isEmpty ? "" : text + "\n\n",
                                             attributes: Self.bodyAttributes)
        attr.append(NSAttributedString(string: message, attributes: [
            .font: Self.bodyFont, .foregroundColor: NSColor.systemRed,
        ]))
        resetRender()
        textView.textStorage?.setAttributedString(attr)
    }

    /// Text laid out by the caller (a dictionary entry); `text` is what ↩ copies.
    func showDocument(_ body: NSAttributedString, text: String, status: String, hint: String) {
        self.text = text
        sources = []
        diffBase = nil
        isFailed = false
        streaming = false
        resetRender()
        textView.textStorage?.setAttributedString(body)
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        self.status.stringValue = status
        self.status.textColor = .tertiaryLabelColor
        setHint(hint)
    }

    func clear() {
        text = ""
        sources = []
        diffBase = nil
        icon.image = nil
        resetRender()
        textView.textStorage?.setAttributedString(NSAttributedString())
    }

    func scroll(by lines: Int) {
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        origin.y = max(0, min(origin.y + CGFloat(lines) * 40, textView.frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    /// Height that fits the whole text, so answers don't scroll — unless they'd be taller than
    /// `maxHeight` (what fits on screen), and only then with a scroller.
    /// Measured off-screen at the panel's fixed text width, so it's right even before layout runs.
    func preferredHeight(panelWidth: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let (lm, tc) = measuring
        tc.size = NSSize(width: panelWidth - 44 + 2 * Self.pillPadding, height: .greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let textHeight = ceil(lm.usedRect(for: tc).height + textView.textContainerInset.height * 2)
        let chrome = Self.headerHeight + Self.textGap + Self.footerHeight
        let maxText = max(maxHeight - chrome, 120)
        let scrolls = textHeight > maxText
        if scroll.hasVerticalScroller != scrolls {
            scroll.hasVerticalScroller = scrolls
            scroll.verticalScrollElasticity = scrolls ? .automatic : .none
        }
        return chrome + min(max(textHeight, 28), maxText)
    }

    /// A second layout of the text view's own storage, so measuring doesn't copy the text and only edits
    /// are laid out again.
    private lazy var measuring: (NSLayoutManager, NSTextContainer) = {
        let lm = NSLayoutManager()
        let tc = NSTextContainer()
        tc.lineFragmentPadding = Self.pillPadding
        lm.addTextContainer(tc)
        textView.textStorage?.addLayoutManager(lm)
        return (lm, tc)
    }()

    // MARK: - Rendering

    static let bodyFont = NSFont.systemFont(ofSize: 15)
    static let bodyAttributes: [NSAttributedString.Key: Any] = {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.paragraphSpacing = 8
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
    }()

    private func render() {
        guard let storage = textView.textStorage else { return }
        let out = NSMutableAttributedString()
        var keep = 0 // characters at the start of the storage that stay as they are
        if let diffBase, let diff = WordDiff.diff(diffBase, text) {
            resetRender()
            out.append(Self.diffText(diff))
        } else {
            let segments = AnswerText.segments(text)
            if segments.count <= settled.count || !segments.starts(with: settled) { resetRender() }
            keep = settledLength
            for i in settled.count..<segments.count {
                out.append(Self.rendered(segments, at: i))
                if i < segments.count - 1 { settledLength = keep + out.length }
            }
            settled = Array(segments.dropLast())
        }
        if !sources.isEmpty { out.append(Self.sourceList(sources)) }
        storage.replaceCharacters(in: NSRange(location: keep, length: storage.length - keep), with: out)
    }

    private func resetRender() {
        settled = []
        settledLength = 0
    }

    /// One segment; how it looks depends only on the segment before it and whether it is the last one.
    private static func rendered(_ segments: [AnswerText.Segment], at i: Int) -> NSAttributedString {
        let last = i == segments.count - 1
        switch segments[i] {
        // Paragraph spacing already separates paragraphs; blank lines would double it.
        case .text(let t):
            let para = NSMutableAttributedString(attributedString: inlineMarkdown(
                t.replacingOccurrences(of: "\n{2,}", with: "\n", options: .regularExpression)))
            if i > 0, case .code = segments[i - 1] { addSpaceAbove(para) }
            if !last { para.append(NSAttributedString(string: "\n", attributes: bodyAttributes)) }
            return para
        case .code(let c):
            return codeBlock(c, terminated: !last)
        }
    }

    /// "earlier question › follow-up": where the answer came from, quietly, like a path bar.
    private static func breadcrumb(_ parent: String, _ title: String) -> NSAttributedString {
        let quiet: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.secondaryLabelColor]
        let short = parent.count > 40 ? parent.prefix(39) + "…" : parent
        let out = NSMutableAttributedString(string: short + "  ›  ", attributes: quiet)
        out.append(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium),
                                                                   .foregroundColor: NSColor.labelColor]))
        return out
    }

    /// Removed words struck through in red, added words highlighted in green.
    private static func diffText(_ parts: [WordDiff.Part]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var previous: WordDiff.Part?
        for part in parts {
            var attrs = bodyAttributes
            let s: String
            switch part {
            case .same(let t):
                s = t
            case .removed(let t):
                s = t
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attrs[.foregroundColor] = NSColor.systemRed.withAlphaComponent(0.85)
            case .added(let t):
                // "~~was~~ were", not "~~was~~were" (display only — the copied text is unchanged).
                if case .removed? = previous { out.append(NSAttributedString(string: " ", attributes: bodyAttributes)) }
                s = t
                attrs[.pill] = NSColor.systemGreen.withAlphaComponent(0.22)
            }
            out.append(NSAttributedString(string: s, attributes: attrs))
            previous = part
        }
        return out
    }

    /// "⌘1 macOS version history · ⌘2 …" — clickable, and the shortcuts open them too.
    private static func sourceList(_ sources: [String]) -> NSAttributedString {
        let small = NSFont.systemFont(ofSize: 13)
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = 8
        let out = NSMutableAttributedString(string: "\n", attributes: [.font: small, .paragraphStyle: p])
        for (i, title) in sources.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "  ·  ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor])) }
            out.append(NSAttributedString(string: "⌘\(i + 1) ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: p]))
            out.append(NSAttributedString(string: title, attributes: [.font: small, .link: Wikipedia.url(for: title), .paragraphStyle: p]))
        }
        return out
    }

    private static let codeFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    /// A full-width rounded box (one text block shared by every line, so they render as one block).
    /// `terminated` ends it with a newline in the code's own font — a body-font newline would make
    /// the last line taller and leave extra space at the bottom of the box.
    private static func codeBlock(_ code: String, terminated: Bool) -> NSAttributedString {
        let block = RoundedTextBlock()
        block.setContentWidth(100, type: .percentageValueType)
        block.setWidth(14, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(14, type: .absoluteValueType, for: .padding, edge: .maxX)
        block.setWidth(11, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(8, type: .absoluteValueType, for: .padding, edge: .maxY) // + the last line's lineSpacing
        let p = NSMutableParagraphStyle()
        p.textBlocks = [block]
        p.lineSpacing = 3
        return NSAttributedString(string: terminated ? code + "\n" : code, attributes: [
            .font: codeFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: p,
        ])
    }

    /// The gap below a code block goes on the text after it: the block's own bottom margin gets
    /// painted with its background.
    private static func addSpaceAbove(_ s: NSMutableAttributedString) {
        let first = (s.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        guard let style = (s.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?
            .mutableCopy() as? NSMutableParagraphStyle else { return }
        style.paragraphSpacingBefore = 10
        s.addAttribute(.paragraphStyle, value: style, range: first)
    }

    /// **bold**, *italic*, `code` — inline only; block-level markdown stays as typed.
    private static func inlineMarkdown(_ s: String) -> NSAttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: s, options: opts) else {
            return NSAttributedString(string: s, attributes: bodyAttributes)
        }
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            var attrs = bodyAttributes
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
                attrs[.pill] = NSColor.labelColor.withAlphaComponent(0.08)
                // Room for the rounded background (drawn wider by RoundedBackgrounds): spacing after
                // the character before and the code's last character, so copied text stays as is.
                if out.length > 0 { out.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: out.length - 1, length: 1)) }
                let code = NSMutableAttributedString(string: String(parsed[run.range].characters), attributes: attrs)
                if code.length > 0 { code.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: code.length - 1, length: 1)) }
                out.append(code)
                continue
            } else if intent.contains(.stronglyEmphasized) {
                attrs[.font] = NSFont.systemFont(ofSize: 15, weight: .semibold)
            } else if intent.contains(.emphasized) {
                attrs[.font] = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
            }
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
        }
        return out
    }

    /// Horizontal room on each side of an inline code background.
    fileprivate static let pillPadding: CGFloat = 3

    // MARK: - Layout

    private func build() {
        textView.textContainer?.replaceLayoutManager(RoundedBackgrounds())
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 16, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 2)
        // Room for pills at line starts: padding, not inset — NSTextView clips drawing to the inset.
        textView.textContainer?.lineFragmentPadding = Self.pillPadding
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.onKey = { [weak self] in self?.forwardKey($0) }

        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false // only for answers taller than the screen allows
        scroll.verticalScrollElasticity = .none
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for label in [status, hint] {
            label.font = .systemFont(ofSize: 12.5)
            label.textColor = .tertiaryLabelColor
        }
        // The hints matter more than the model name when the footer gets crowded.
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        hint.setContentCompressionResistancePriority(.required, for: .horizontal)
        hint.alignment = .right

        let footerLine = NSBox()
        footerLine.boxType = .separator

        for v in [icon, title, scroll, footerLine, spinner, status, hint] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            icon.widthAnchor.constraint(equalToConstant: 30),
            icon.heightAnchor.constraint(equalToConstant: 30),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

            scroll.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22 - Self.pillPadding),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22 + Self.pillPadding),
            scroll.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -Self.textGap),

            footerLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.footerHeight),

            spinner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            spinner.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.footerHeight / 2),
            status.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 6),
            status.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            hint.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: 12),
        ])
    }
}

/// Code block background as macOS draws grouped content: a borderless system fill with soft corners.
private final class RoundedTextBlock: NSTextBlock {
    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange,
                                 layoutManager: NSLayoutManager) {
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: frameRect, xRadius: 12, yRadius: 12).fill()
    }
}

private extension NSAttributedString.Key {
    static let pill = NSAttributedString.Key("BlinkPill")
}

/// Draws `.pill` runs (inline code, diff highlights) as rounded backgrounds a little wider than the text.
/// Not `.backgroundColor`: AppKit clips that to the line fragment, cutting pills at line starts and the last line.
private final class RoundedBackgrounds: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let tc = textContainers.first else { return }
        let pad = AnswerView.pillPadding
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.pill, in: chars) { value, range, _ in
            guard let color = value as? NSColor,
                  let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            color.setFill()
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
                let g = NSIntersectionRange(glyphs, lineGlyphs)
                guard g.length > 0 else { return }
                let box = self.boundingRect(forGlyphRange: g, in: tc)
                let baseline = line.minY + self.location(forGlyphAt: g.location).y
                let r = NSRect(x: box.minX - pad + origin.x, y: baseline - font.ascender - 1.5 + origin.y,
                               width: box.width + pad, height: font.ascender - font.descender + 3)
                NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            }
        }
    }
}

/// Selectable text that hands non-⌘ keystrokes back to the search field.
private final class AnswerTextView: NSTextView {
    var onKey: (NSEvent) -> Void = { _ in }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event) } else { onKey(event) }
    }
}
