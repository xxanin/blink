import AppKit
import BlinkCore

final class AIProvider: Provider {
    var clipboardText: () -> String? = { NSPasteboard.general.string(forType: .string) }
    var clipboardImage: () -> NSImage? = { NSImage(pasteboard: NSPasteboard.general) }
    var selection: Selection?

    enum Input {
        case selection(Selection)
        case text(String)
        case image(ClipImage)

        var text: String? {
            switch self {
            case .selection(let s): return s.text
            case .text(let t): return t
            case .image: return nil
            }
        }
    }

    private struct InputPreview {
        let input: Input?
        let preview: String
    }

    private struct ClipboardEntry {
        let changeCount: Int
        let content: InputPreview
    }

    private var clip: ClipboardEntry?

    private static let maxClipboardChars = 12_000 // keeps prompt + reply inside the 8k context
    private static let explicitScore = ResultItem.topScore
    private static let namedTransformScore = 880.0
    private static let minSuggestionScore = 200.0
    private static let suggestionWeight = 0.85
    private static let askMaxTokens = 768
    private static let imageMaxTokens = 1024
    private static let maxReplyTokens = 2048
    private static let transformTokenHeadroom = 256
    private static let instructTokenHeadroom = 512
    private static let previewScanChars = 200
    private static let previewChars = 70
    private static let jpegMaxSide: CGFloat = 1536
    private static let jpegQuality = 0.85

    private var backend: AIBackend { AI.backend }

    func panelWillShow() { backend.refreshStatus() }
    func resetClipboardCache() { clip = nil }
    func panelDidHide() { selection = nil }

    func results(for query: String) -> [ResultItem] {
        let parsed = AIQuery.parse(query)
        switch parsed {
        case .ask(let question)?:
            return [askItem(question, score: Self.explicitScore)]
        case .instruct(let instruction)?:
            return [instructItem(instruction)]
        default:
            break
        }
        guard backend.status != .unavailable else { return [] }
        if case .transform(let t)? = parsed {
            return [transformItem(t, score: Self.namedTransformScore)]
        }
        guard query.count >= 2 else { return [] }
        return Transform.Kind.allCases.compactMap { kind in
            let best = ([kind.title] + kind.keywords).compactMap { FuzzyMatcher.score(query, $0) }.max()
            guard let best, best >= Self.minSuggestionScore else { return nil }
            return transformItem(Transform(kind: kind), score: best * Self.suggestionWeight)
        }
    }

    func fallbackItem(for query: String) -> ResultItem? {
        guard backend.status != .unavailable, AIQuery.parse(query) == nil else { return nil }
        var item = askItem(query, score: 0)
        item.subtitle = "Ask \(backend.model)"
        return item
    }

    static func wantsModel(_ query: String) -> Bool {
        AIQuery.parse(query) != nil
    }

    // Deep and muted so white glyphs stay crisp on the tiles; text and icons use its `readable` variant.
    static let tint = NSColor(srgbRed: 0.09, green: 0.48, blue: 0.56, alpha: 1)
    static var askIcon: NSImage { Icons.tile("sparkles", tint) }

    private func askItem(_ question: String, score: Double) -> ResultItem {
        guard !question.isEmpty else {
            return ResultItem(title: "Ask AI…", subtitle: "Type your question", icon: .image(Self.askIcon),
                              actionHint: "Ask", score: score, perform: { _ in .setQuery("? ") })
        }
        let subtitle = backend.status == .unavailable ? backend.unavailableHint : "Ask \(backend.model)"
        let request = AIRequest(title: question, icon: Self.askIcon, system: Self.askSystemPrompt(lookup: true),
                                prompt: question, maxTokens: Self.askMaxTokens, rawCopy: false, question: question)
        return ResultItem(title: question, subtitle: subtitle, icon: .image(Self.askIcon), actionHint: "Ask",
                          score: score, perform: { _ in .ai(request) })
    }

    private func transformItem(_ t: Transform, score: Double) -> ResultItem {
        let icon = Icons.tile(Self.symbol(t.kind), Self.tint)
        let current = currentInput()
        let fail: (String) -> ResultItem = { msg in
            ResultItem(title: t.title, subtitle: msg, icon: .image(icon), actionHint: "",
                       score: score, perform: { _ in NSSound.beep(); return .refresh })
        }
        switch current.input {
        case nil:
            return fail("Select or copy some text first")
        case .image(let clip)?:
            guard let instruction = t.imageInstruction(fallbackLanguage: Self.systemLanguage) else {
                return fail("Works on text — the clipboard has an image")
            }
            let request = AIRequest(title: t.title, icon: icon, system: Transform.imageSystemPrompt,
                                    prompt: instruction, maxTokens: Self.imageMaxTokens, rawCopy: false, question: nil)
            return ResultItem(title: t.title, subtitle: current.preview, icon: .image(icon), actionHint: "Run",
                              score: score, perform: { _ in Self.withImage(request, clip) })
        case let input?:
            let text = input.text ?? ""
            if text.count > Self.maxClipboardChars {
                return fail("Text is too long (\(text.count) characters, max \(Self.maxClipboardChars))")
            }
            let request = AIRequest(
                title: t.title, icon: icon, system: Transform.systemPrompt,
                prompt: t.prompt(for: text, fallbackLanguage: Self.systemLanguage),
                maxTokens: Self.replyTokens(for: text, headroom: Self.transformTokenHeadroom),
                rawCopy: true, question: nil,
                replaces: Self.replaceable(input), diffBase: t.kind == .fix ? text : nil)
            return ResultItem(title: t.title, subtitle: current.preview, icon: .image(icon),
                              actionHint: "Run", score: score, perform: { _ in .ai(request) })
        }
    }

    private func instructItem(_ instruction: String) -> ResultItem {
        let icon = Icons.tile("wand.and.stars", Self.tint)
        let current = currentInput()
        guard !instruction.isEmpty, let input = current.input else {
            let subtitle = current.input == nil ? "Select or copy some text or an image first"
                : "Type an instruction, e.g. “make it a numbered list”"
            return ResultItem(title: "Apply Instruction…", subtitle: subtitle, icon: .image(icon),
                              actionHint: "Instruct", score: Self.explicitScore, perform: { _ in .setQuery("> ") })
        }
        if case .image(let clip) = input {
            let request = AIRequest(title: instruction, icon: icon, system: Transform.imageSystemPrompt,
                                    prompt: instruction, maxTokens: Self.imageMaxTokens, rawCopy: false, question: nil)
            return ResultItem(title: instruction, subtitle: current.preview, icon: .image(icon), actionHint: "Run",
                              score: Self.explicitScore, perform: { _ in Self.withImage(request, clip) })
        }
        let text = input.text ?? ""
        let request = AIRequest(title: instruction, icon: icon, system: Transform.systemPrompt,
                                prompt: "\(instruction)\n\nText:\n\(text)",
                                maxTokens: Self.replyTokens(for: text, headroom: Self.instructTokenHeadroom),
                                rawCopy: true, question: nil, replaces: Self.replaceable(input))
        return ResultItem(title: instruction, subtitle: current.preview, icon: .image(icon), actionHint: "Run",
                          score: Self.explicitScore, perform: { _ in .ai(request) })
    }

    static func followUp(to base: AIRequest, answer: String, text: String) -> AIRequest {
        let isQuestion = base.question != nil
        let prompt = isQuestion
            ? "Earlier question:\n\(base.prompt)\n\nYour answer:\n\(answer)\n\nFollow-up question:\n\(text)"
            : "\(base.prompt)\n\nYour result:\n\(answer)\n\nRevise your result: \(text)"
        return AIRequest(title: text, icon: base.icon, system: base.system, prompt: prompt, image: base.image,
                         maxTokens: base.maxTokens, rawCopy: base.rawCopy, question: isQuestion ? text : nil,
                         replaces: base.replaces, diffBase: base.diffBase, thread: base.historyTitle)
    }

    // About 4 characters per token, so half the length leaves room for the reply to grow.
    private static func replyTokens(for text: String, headroom: Int) -> Int {
        min(maxReplyTokens, text.count / 2 + headroom)
    }

    // Encoding a screenshot takes a noticeable moment, so it happens on Return, not while typing.
    private static func withImage(_ request: AIRequest, _ clip: ClipImage) -> ResultItem.Outcome {
        guard let jpeg = clip.jpeg else { NSSound.beep(); return .refresh }
        var request = request
        request.image = jpeg
        return .ai(request)
    }

    private static func replaceable(_ input: Input) -> Selection? {
        if case .selection(let s) = input, s.editable { return s }
        return nil
    }

    private func currentInput() -> InputPreview {
        if let selection {
            return InputPreview(input: .selection(selection), preview: "Selection: " + Self.preview(selection.text))
        }
        let count = NSPasteboard.general.changeCount
        if let clip, clip.changeCount == count { return clip.content }
        let content = readClipboard()
        clip = ClipboardEntry(changeCount: count, content: content)
        return content
    }

    private func readClipboard() -> InputPreview {
        let text = clipboardText()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !text.isEmpty {
            return InputPreview(input: .text(text), preview: "Clipboard: " + Self.preview(text))
        }
        if let image = clipboardImage(), image.isValid {
            let size = image.size
            return InputPreview(input: .image(ClipImage(image)),
                                preview: "Clipboard: image \(Int(size.width))×\(Int(size.height))")
        }
        return InputPreview(input: nil, preview: "")
    }

    static func debugJPEG(_ image: NSImage) -> Data? { jpeg(image) }

    fileprivate static func jpeg(_ image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let scale = min(1, jpegMaxSide / CGFloat(max(cg.width, cg.height)))
        let width = Int(CGFloat(cg.width) * scale), height = Int(CGFloat(cg.height) * scale)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(.white) // transparent screenshots would turn black
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let scaled = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg,
                                                                 properties: [.compressionFactor: jpegQuality])
    }

    static func askSystemPrompt(lookup: Bool) -> String {
        let today = Date().formatted(date: .complete, time: .omitted)
        let base = """
            You answer quick questions typed into a Mac launcher. Today is \(today). \
            Be correct and brief: at most three short sentences, or one code block plus one sentence. \
            No preamble. Prefer macOS commands and tools. \
            Put any command or code to run in one fenced code block, several commands on separate lines of it — \
            never in inline backticks.
            """
        guard lookup else { return base }
        return base + """
             If a correct answer depends on current or recent information — news, prices, rates, scores, weather, \
            release versions, anything that may have changed after your training data — reply with exactly \
            `SEARCH: <title 1> | <title 2>` and nothing else, naming the one or two English Wikipedia articles most \
            likely to contain the answer. For "latest" or "newest" questions prefer list or history articles that \
            track every release (e.g. `SEARCH: List of iPhone models | macOS version history`) over a page about \
            a version you already know — newer ones may exist. Otherwise answer directly; if you're not sure, say so.
            """
    }

    static func groundedSystemPrompt() -> String {
        askSystemPrompt(lookup: false) + """
             Answer from the Wikipedia pages linked below; they are newer than your training data, so prefer them over what you remember. \
            Reply with the facts asked for — no commands unless the question asks how to do something. \
            If they don't contain the answer, say you couldn't find it. Don't mention Wikipedia or the pages, \
            and don't add citation markers like [1].
            """
    }

    static var systemLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    private static func preview(_ s: String) -> String {
        let head = s.prefix(previewScanChars).split(whereSeparator: \.isNewline).joined(separator: " ")
        return head.count > previewChars || s.count > previewScanChars ? String(head.prefix(previewChars)) + "…" : head
    }

    private static func symbol(_ kind: Transform.Kind) -> String {
        switch kind {
        case .fix: return "checkmark.circle.fill"
        case .formal: return "briefcase.fill"
        case .casual: return "face.smiling.fill"
        case .shorter: return "arrow.down.right.and.arrow.up.left"
        case .summarize: return "text.alignleft"
        case .explain: return "questionmark.bubble.fill"
        case .translate: return "character.bubble.fill"
        }
    }
}

struct AIRequest {
    let title: String
    let icon: NSImage
    let system: String
    let prompt: String
    var image: Data? = nil
    let maxTokens: Int
    // Transforms copy the result verbatim; answers copy just the code when there's a single block.
    let rawCopy: Bool
    let question: String?
    var replaces: Selection? = nil
    var diffBase: String? = nil
    var allowsFollowUp = true
    var thread: String? = nil

    var historyTitle: String { thread.map { "\($0) › \(title)" } ?? title }
    var parentTitle: String? { thread?.components(separatedBy: " › ").last }
}

final class ClipImage {
    let image: NSImage
    lazy var jpeg: Data? = AIProvider.jpeg(image)

    init(_ image: NSImage) { self.image = image }
}
