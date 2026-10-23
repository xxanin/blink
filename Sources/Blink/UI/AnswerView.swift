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
        render()
        spinner.isHidden = false
        spinner.startAnimation(nil)
        status.stringValue = "Waiting for \(model)…"
        status.textColor = .tertiaryLabelColor
        hint.stringValue = "esc Back"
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
            self.textView.scrollToEndOfDocument(nil)
        }
    }

    /// Progress while the reply hasn't started (e.g. "Reading Wikipedia: …").
    func setStatus(_ text: String) {
        status.stringValue = text
    }

    func setHint(_ text: String) {
        hint.stringValue = text
    }

    /// - Parameters:
    ///   - sources: Wikipedia articles the answer was based on, listed (and linked) under it.
    ///   - note: extra footer text, e.g. when the answer came from the history.
    func finish(model: String, stats: AIStats, request: AIRequest, sources: [String] = [], note: String? = nil) {
        self.sources = sources
        diffBase = request.diffBase
        render()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        status.stringValue = [model, String(format: "%.1f s", stats.seconds), note].compactMap { $0 }.joined(separator: " · ")
        hint.stringValue = Self.hints(for: request, text: text)
    }

    /// The footer's keyboard hints, e.g. "↩ Replace · ⇧↩ Copy · ⇥ Follow up · esc Back".
    static func hints(for request: AIRequest, text: String) -> String {
        let copy = !request.rawCopy && AnswerText.hasSingleCodeBlock(text) ? "Copy Code" : "Copy"
        let parts: [String?] = text.isEmpty ? ["esc Back"] : [
            request.replaces != nil ? "↩ Replace" : "↩ \(copy)",
            request.replaces != nil ? "⇧↩ \(copy)" : nil,
            request.allowsFollowUp ? "⇥ Follow up" : nil,
            request.question != nil ? "⌘↩ \(Settings.searchEngine.name)" : nil,
            "esc Back",
        ]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// ⌘1, ⌘2… open the listed sources.
    func sourceURL(_ index: Int) -> URL? {
        sources.indices.contains(index) ? Wikipedia.url(for: sources[index]) : nil
    }

    func fail(_ message: String) {
        isFailed = true
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        status.stringValue = "Failed"
        status.textColor = .systemRed
        hint.stringValue = "esc Back"
        let attr = NSMutableAttributedString(string: text.isEmpty ? "" : text + "\n\n",
                                             attributes: Self.bodyAttributes)
        attr.append(NSAttributedString(string: message, attributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: NSColor.systemRed,
        ]))
        textView.textStorage?.setAttributedString(attr)
    }

    func clear() {
        text = ""
        sources = []
        diffBase = nil
        icon.image = nil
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
        let storage = NSTextStorage(attributedString: textView.attributedString())
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: NSSize(width: panelWidth - 44, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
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

    // MARK: - Rendering

    private static let bodyFont = NSFont.systemFont(ofSize: 16)
    private static let bodyAttributes: [NSAttributedString.Key: Any] = {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 3
        p.paragraphSpacing = 8
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
    }()

    private func render() {
        let out = NSMutableAttributedString()
        if let diffBase, let diff = WordDiff.diff(diffBase, text) {
            out.append(Self.diffText(diff))
        } else {
            let segments = AnswerText.segments(text)
            for (i, seg) in segments.enumerated() {
                let last = i == segments.count - 1
                switch seg {
                // Paragraph spacing already separates paragraphs; blank lines would double it.
                case .text(let t):
                    let para = NSMutableAttributedString(attributedString: Self.inlineMarkdown(
                        t.replacingOccurrences(of: "\n{2,}", with: "\n", options: .regularExpression)))
                    if i > 0, case .code = segments[i - 1] { Self.addSpaceAbove(para) }
                    out.append(para)
                    if !last { out.append(NSAttributedString(string: "\n", attributes: Self.bodyAttributes)) }
                case .code(let c): out.append(Self.codeBlock(c, terminated: !last))
                }
            }
        }
        if !sources.isEmpty { out.append(Self.sourceList(sources)) }
        textView.textStorage?.setAttributedString(out)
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
                attrs[.backgroundColor] = NSColor.systemGreen.withAlphaComponent(0.22)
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
        block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(12, type: .absoluteValueType, for: .padding, edge: .maxX)
        block.setWidth(9, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(6, type: .absoluteValueType, for: .padding, edge: .maxY) // + the last line's lineSpacing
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
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
                attrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.08)
                // Room for the rounded background (drawn wider by RoundedBackgrounds): spacing after
                // the character before and the code's last character, so copied text stays as is.
                if out.length > 0 { out.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: out.length - 1, length: 1)) }
                let code = NSMutableAttributedString(string: String(parsed[run.range].characters), attributes: attrs)
                if code.length > 0 { code.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: code.length - 1, length: 1)) }
                out.append(code)
                continue
            } else if intent.contains(.stronglyEmphasized) {
                attrs[.font] = NSFont.systemFont(ofSize: 16, weight: .semibold)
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
        textView.textContainer?.lineFragmentPadding = 0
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
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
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

/// Code block background as macOS draws them: rounded, with a soft fill and a hairline edge.
private final class RoundedTextBlock: NSTextBlock {
    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange,
                                 layoutManager: NSLayoutManager) {
        let box = NSBezierPath(roundedRect: frameRect.insetBy(dx: 0.25, dy: 0.25), xRadius: 8, yRadius: 8)
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        box.fill()
        NSColor.labelColor.withAlphaComponent(0.1).setStroke()
        box.lineWidth = 0.5
        box.stroke()
    }
}

/// Draws text backgrounds (inline code, diff highlights) as rounded pills a little wider than the text.
private final class RoundedBackgrounds: NSLayoutManager {
    override func fillBackgroundRectArray(_ rectArray: UnsafePointer<NSRect>, count rectCount: Int,
                                          forCharacterRange charRange: NSRange, color: NSColor) {
        let pad = AnswerView.pillPadding
        for i in 0..<rectCount {
            var r = rectArray[i]
            r.origin.x -= pad
            r.size.width += pad
            r = r.insetBy(dx: 0, dy: 1.5)
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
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
