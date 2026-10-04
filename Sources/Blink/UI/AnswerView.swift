import AppKit
import BlinkCore

/// Shows a streamed model reply below the search field: header, scrollable text, status footer.
final class AnswerView: NSView {
    static let headerHeight: CGFloat = 46
    static let footerHeight: CGFloat = 30
    static let maxTextHeight: CGFloat = 380

    /// Keystrokes typed while the text has focus go back to the search field.
    var forwardKey: (NSEvent) -> Void = { _ in }

    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let textView = AnswerTextView()
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")

    private(set) var text = ""
    private(set) var isFailed = false
    private var renderPending = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - State

    func start(_ request: AIRequest, model: String) {
        icon.image = request.icon
        title.stringValue = request.title
        text = ""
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

    func finish(model: String, stats: Ollama.Stats, rawCopy: Bool) {
        render()
        spinner.stopAnimation(nil)
        spinner.isHidden = true
        status.stringValue = String(format: "%@ · %.1f s", model, stats.seconds)
        hint.stringValue = text.isEmpty ? "esc Back"
            : !rawCopy && AnswerText.hasSingleCodeBlock(text) ? "↩ Copy Code · esc Back" : "↩ Copy · esc Back"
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
            .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.systemRed,
        ]))
        textView.textStorage?.setAttributedString(attr)
    }

    func clear() {
        text = ""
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

    /// Height that fits the current text, capped so long answers scroll.
    /// Measured off-screen at the panel's fixed text width, so it's right even before layout runs.
    func preferredHeight(panelWidth: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: textView.attributedString())
        let lm = NSLayoutManager()
        let tc = NSTextContainer(size: NSSize(width: panelWidth - 44, height: .greatestFiniteMagnitude))
        tc.lineFragmentPadding = 0
        lm.addTextContainer(tc)
        storage.addLayoutManager(lm)
        lm.ensureLayout(for: tc)
        let textHeight = lm.usedRect(for: tc).height + textView.textContainerInset.height * 2
        return Self.headerHeight + min(max(textHeight, 28), Self.maxTextHeight) + Self.footerHeight
    }

    // MARK: - Rendering

    private static let bodyFont = NSFont.systemFont(ofSize: 14)
    private static let bodyAttributes: [NSAttributedString.Key: Any] = {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.paragraphSpacing = 6
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: p]
    }()

    private func render() {
        let out = NSMutableAttributedString()
        for (i, seg) in AnswerText.segments(text).enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n", attributes: Self.bodyAttributes)) }
            switch seg {
            case .text(let t): out.append(Self.inlineMarkdown(t))
            case .code(let c): out.append(Self.codeBlock(c))
            }
        }
        textView.textStorage?.setAttributedString(out)
    }

    private static func codeBlock(_ code: String) -> NSAttributedString {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacing = 6
        p.headIndent = 8
        p.firstLineHeadIndent = 8
        return NSAttributedString(string: code, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
            .foregroundColor: NSColor.labelColor,
            .backgroundColor: NSColor.labelColor.withAlphaComponent(0.07),
            .paragraphStyle: p,
        ])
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
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
                attrs[.backgroundColor] = NSColor.labelColor.withAlphaComponent(0.07)
            } else if intent.contains(.stronglyEmphasized) {
                attrs[.font] = NSFont.systemFont(ofSize: 14, weight: .semibold)
            } else if intent.contains(.emphasized) {
                attrs[.font] = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
            }
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
        }
        return out
    }

    // MARK: - Layout

    private func build() {
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 14, weight: .medium)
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
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for label in [status, hint] {
            label.font = .systemFont(ofSize: 11.5)
            label.textColor = .tertiaryLabelColor
        }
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
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -20),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

            scroll.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 22),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -22),
            scroll.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -4),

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

/// Selectable text that hands non-⌘ keystrokes back to the search field.
private final class AnswerTextView: NSTextView {
    var onKey: (NSEvent) -> Void = { _ in }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event) } else { onKey(event) }
    }
}
