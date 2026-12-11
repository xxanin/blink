import AppKit
import BlinkCore

final class AnswerView: NSView {
    static let headerHeight: CGFloat = 52
    static let footerHeight: CGFloat = 34
    static let textGap: CGFloat = 14

    var forwardKey: (NSEvent) -> Void = { _ in }

    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    // TextKit 1 like `measuring`: the two must lay out identically.
    private let textView = AnswerTextView(usingTextLayoutManager: false)
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")

    private(set) var text = ""
    private(set) var isFailed = false
    private var sources: [String] = []
    private var diffBase: String?
    var statusText: String { status.stringValue }
    var displayedText: String { textView.string }
    private var renderPending = false
    // Segments before the last don't change while streaming, so only what follows them is rendered again.
    private var settled: [AnswerText.Segment] = []
    private var settledLength = 0
    private var streaming = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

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
        // One layout pass per run-loop turn for bursts of tokens.
        guard !renderPending else { return }
        renderPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.renderPending = false
            self.render()
            if self.streaming { self.textView.scrollToEndOfDocument(nil) }
        }
    }

    func setStatus(_ text: String) {
        status.stringValue = text
    }

    func setHint(_ text: String) {
        hint.attributedStringValue = KeyHints.attributed(text)
    }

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
        origin.y = max(0, min(origin.y + CGFloat(lines) * Self.lineScrollStep, textView.frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    // Measured off-screen at the panel's fixed text width, so it's right even before layout runs.
    func preferredHeight(panelWidth: CGFloat, maxHeight: CGFloat) -> CGFloat {
        let container = measuring.container
        container.size = NSSize(width: panelWidth - 2 * Self.textInset + 2 * Self.pillPadding, height: .greatestFiniteMagnitude)
        measuring.layoutManager.ensureLayout(for: container)
        let textHeight = ceil(measuring.layoutManager.usedRect(for: container).height + textView.textContainerInset.height * 2)
        let chrome = Self.headerHeight + Self.textGap + Self.footerHeight
        let maxText = max(maxHeight - chrome, Self.minScrollingTextHeight)
        let scrolls = textHeight > maxText
        if scroll.hasVerticalScroller != scrolls {
            scroll.hasVerticalScroller = scrolls
            scroll.verticalScrollElasticity = scrolls ? .automatic : .none
        }
        return chrome + min(max(textHeight, Self.minTextHeight), maxText)
    }

    private struct Measuring {
        let layoutManager: NSLayoutManager
        let container: NSTextContainer
    }

    // A second layout of the view's own storage: no copy of the text, and only edits are laid out again.
    private lazy var measuring: Measuring = {
        let layoutManager = NSLayoutManager()
        let container = NSTextContainer()
        container.lineFragmentPadding = Self.pillPadding
        layoutManager.addTextContainer(container)
        textView.textStorage?.addLayoutManager(layoutManager)
        return Measuring(layoutManager: layoutManager, container: container)
    }()

    private static let lineScrollStep: CGFloat = 40
    private static let textInset: CGFloat = 22
    private static let minScrollingTextHeight: CGFloat = 120
    private static let minTextHeight: CGFloat = 28
    private static let bodyFontSize: CGFloat = 15
    private static let smallFontSize: CGFloat = 13
    private static let titleFontSize: CGFloat = 16
    private static let footerFontSize: CGFloat = 12.5
    private static let lineSpacing: CGFloat = 3
    private static let paragraphSpacing: CGFloat = 8
    private static let breadcrumbMaxLength = 40
    private static let removedAlpha: CGFloat = 0.85
    private static let addedAlpha: CGFloat = 0.22
    private static let inlineCodeAlpha: CGFloat = 0.08
    private static let codeBlockHorizontalPadding: CGFloat = 14
    private static let codeBlockTopPadding: CGFloat = 11
    private static let codeBlockBottomPadding: CGFloat = 8
    private static let spaceAfterCodeBlock: CGFloat = 10
    private static let iconLeading: CGFloat = 18
    private static let iconTop: CGFloat = 10
    private static let iconSize: CGFloat = 30
    private static let titleGap: CGFloat = 10
    private static let trailingInset: CGFloat = 20
    private static let statusGap: CGFloat = 6
    private static let hintGap: CGFloat = 12

    static let bodyFont = NSFont.systemFont(ofSize: bodyFontSize)
    static let bodyAttributes: [NSAttributedString.Key: Any] = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.paragraphSpacing = paragraphSpacing
        return [.font: bodyFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
    }()

    private func render() {
        guard let storage = textView.textStorage else { return }
        let out = NSMutableAttributedString()
        var keep = 0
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

    private static func rendered(_ segments: [AnswerText.Segment], at i: Int) -> NSAttributedString {
        let last = i == segments.count - 1
        switch segments[i] {
        case .text(let body):
            // Paragraph spacing already separates paragraphs; blank lines would double it.
            let para = NSMutableAttributedString(attributedString: inlineMarkdown(
                body.replacingOccurrences(of: "\n{2,}", with: "\n", options: .regularExpression)))
            if i > 0, case .code = segments[i - 1] { addSpaceAbove(para) }
            if !last { para.append(NSAttributedString(string: "\n", attributes: bodyAttributes)) }
            return para
        case .code(let code):
            return codeBlock(code, terminated: !last)
        }
    }

    private static func breadcrumb(_ parent: String, _ title: String) -> NSAttributedString {
        let quiet: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: titleFontSize), .foregroundColor: NSColor.secondaryLabelColor]
        let short = parent.count > breadcrumbMaxLength ? parent.prefix(breadcrumbMaxLength - 1) + "…" : parent
        let out = NSMutableAttributedString(string: short + "  ›  ", attributes: quiet)
        out.append(NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: titleFontSize, weight: .medium),
                                                                   .foregroundColor: NSColor.labelColor]))
        return out
    }

    private static func diffText(_ parts: [WordDiff.Part]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var previous: WordDiff.Part?
        for part in parts {
            var attrs = bodyAttributes
            let words: String
            switch part {
            case .same(let same):
                words = same
            case .removed(let removed):
                words = removed
                attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                attrs[.foregroundColor] = NSColor.systemRed.withAlphaComponent(removedAlpha)
            case .added(let added):
                // Display only: "~~was~~ were", not "~~was~~were"; the copied text is unchanged.
                if case .removed? = previous { out.append(NSAttributedString(string: " ", attributes: bodyAttributes)) }
                words = added
                attrs[.pill] = NSColor.systemGreen.withAlphaComponent(addedAlpha)
            }
            out.append(NSAttributedString(string: words, attributes: attrs))
            previous = part
        }
        return out
    }

    private static func sourceList(_ sources: [String]) -> NSAttributedString {
        let small = NSFont.systemFont(ofSize: smallFontSize)
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = paragraphSpacing
        let out = NSMutableAttributedString(string: "\n", attributes: [.font: small, .paragraphStyle: style])
        for (i, title) in sources.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "  ·  ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor])) }
            out.append(NSAttributedString(string: "⌘\(i + 1) ", attributes: [.font: small, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: style]))
            out.append(NSAttributedString(string: title, attributes: [.font: small, .link: Wikipedia.url(for: title), .paragraphStyle: style]))
        }
        return out
    }

    private static let codeFont = NSFont.monospacedSystemFont(ofSize: smallFontSize, weight: .regular)

    // The newline is in the code font: a body-font one would make the last line taller.
    private static func codeBlock(_ code: String, terminated: Bool) -> NSAttributedString {
        let block = RoundedTextBlock()
        block.setContentWidth(100, type: .percentageValueType)
        block.setWidth(codeBlockHorizontalPadding, type: .absoluteValueType, for: .padding, edge: .minX)
        block.setWidth(codeBlockHorizontalPadding, type: .absoluteValueType, for: .padding, edge: .maxX)
        block.setWidth(codeBlockTopPadding, type: .absoluteValueType, for: .padding, edge: .minY)
        block.setWidth(codeBlockBottomPadding, type: .absoluteValueType, for: .padding, edge: .maxY)
        let style = NSMutableParagraphStyle()
        style.textBlocks = [block]
        style.lineSpacing = lineSpacing
        return NSAttributedString(string: terminated ? code + "\n" : code, attributes: [
            .font: codeFont,
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: style,
        ])
    }

    // The block's own bottom margin would be painted with its background, so the gap goes on the text after it.
    private static func addSpaceAbove(_ text: NSMutableAttributedString) {
        let first = (text.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        guard let style = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?
            .mutableCopy() as? NSMutableParagraphStyle else { return }
        style.paragraphSpacingBefore = spaceAfterCodeBlock
        text.addAttribute(.paragraphStyle, value: style, range: first)
    }

    private static func inlineMarkdown(_ markdown: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else {
            return NSAttributedString(string: markdown, attributes: bodyAttributes)
        }
        let out = NSMutableAttributedString()
        for run in parsed.runs {
            var attrs = bodyAttributes
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                attrs[.font] = NSFont.monospacedSystemFont(ofSize: smallFontSize, weight: .regular)
                attrs[.pill] = NSColor.labelColor.withAlphaComponent(inlineCodeAlpha)
                // Room for the wider rounded background as kerning, so copied text stays as is.
                if out.length > 0 { out.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: out.length - 1, length: 1)) }
                let code = NSMutableAttributedString(string: String(parsed[run.range].characters), attributes: attrs)
                if code.length > 0 { code.addAttribute(.kern, value: Self.pillPadding, range: NSRange(location: code.length - 1, length: 1)) }
                out.append(code)
                continue
            } else if intent.contains(.stronglyEmphasized) {
                attrs[.font] = NSFont.systemFont(ofSize: bodyFontSize, weight: .semibold)
            } else if intent.contains(.emphasized) {
                attrs[.font] = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
            }
            if let link = run.link { attrs[.link] = link }
            out.append(NSAttributedString(string: String(parsed[run.range].characters), attributes: attrs))
        }
        return out
    }

    fileprivate static let pillPadding: CGFloat = 3

    private func build() {
        textView.textContainer?.replaceLayoutManager(RoundedBackgrounds())
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: Self.titleFontSize, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 0, height: 2)
        // Padding, not inset: NSTextView clips drawing to the inset, which would cut pills at line starts.
        textView.textContainer?.lineFragmentPadding = Self.pillPadding
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.onKey = { [weak self] in self?.forwardKey($0) }

        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        for label in [status, hint] {
            label.font = .systemFont(ofSize: Self.footerFontSize)
            label.textColor = .tertiaryLabelColor
        }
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
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconLeading),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: Self.iconTop),
            icon.widthAnchor.constraint(equalToConstant: Self.iconSize),
            icon.heightAnchor.constraint(equalToConstant: Self.iconSize),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Self.titleGap),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.trailingInset),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),

            scroll.topAnchor.constraint(equalTo: topAnchor, constant: Self.headerHeight),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.textInset - Self.pillPadding),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.textInset + Self.pillPadding),
            scroll.bottomAnchor.constraint(equalTo: footerLine.topAnchor, constant: -Self.textGap),

            footerLine.leadingAnchor.constraint(equalTo: leadingAnchor),
            footerLine.trailingAnchor.constraint(equalTo: trailingAnchor),
            footerLine.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.footerHeight),

            spinner.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.iconLeading),
            spinner.centerYAnchor.constraint(equalTo: bottomAnchor, constant: -Self.footerHeight / 2),
            status.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: Self.statusGap),
            status.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            hint.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.trailingInset),
            hint.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: status.trailingAnchor, constant: Self.hintGap),
        ])
    }
}

private final class RoundedTextBlock: NSTextBlock {
    private static let fillAlpha: CGFloat = 0.06
    private static let cornerRadius: CGFloat = 12

    override func drawBackground(withFrame frameRect: NSRect, in controlView: NSView?, characterRange charRange: NSRange,
                                 layoutManager: NSLayoutManager) {
        NSColor.labelColor.withAlphaComponent(Self.fillAlpha).setFill()
        NSBezierPath(roundedRect: frameRect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
    }
}

private extension NSAttributedString.Key {
    static let pill = NSAttributedString.Key("BlinkPill")
}

// Not `.backgroundColor`: AppKit clips that to the line fragment, cutting pills at line starts and the last line.
private final class RoundedBackgrounds: NSLayoutManager {
    private static let verticalOverhang: CGFloat = 1.5
    private static let cornerRadius: CGFloat = 4

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let pad = AnswerView.pillPadding
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        storage.enumerateAttribute(.pill, in: chars) { value, range, _ in
            guard let color = value as? NSColor,
                  let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont else { return }
            color.setFill()
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
                let lineRange = NSIntersectionRange(glyphs, lineGlyphs)
                guard lineRange.length > 0 else { return }
                let box = self.boundingRect(forGlyphRange: lineRange, in: container)
                let baseline = line.minY + self.location(forGlyphAt: lineRange.location).y
                let overhang = Self.verticalOverhang
                let rect = NSRect(x: box.minX - pad + origin.x, y: baseline - font.ascender - overhang + origin.y,
                                  width: box.width + pad, height: font.ascender - font.descender + 2 * overhang)
                NSBezierPath(roundedRect: rect, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
            }
        }
    }
}

private final class AnswerTextView: NSTextView {
    var onKey: (NSEvent) -> Void = { _ in }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { super.keyDown(with: event) } else { onKey(event) }
    }
}
