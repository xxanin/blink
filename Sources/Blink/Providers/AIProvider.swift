import AppKit
import BlinkCore

/// "? question" → ask the local model. "fix", "translate pl", "summarize"… → transform clipboard text.
final class AIProvider: Provider {
    /// Overridable for --selftest so it doesn't touch the real clipboard.
    var clipboardText: () -> String? = { NSPasteboard.general.string(forType: .string) }

    // Clipboard text + preview, re-read only when the pasteboard changes (results run per keystroke).
    private var clip: (changeCount: Int, text: String, preview: String)?

    private static let maxClipboardChars = 12_000 // keeps prompt + reply inside the 8k context
    private let ollama = Ollama.shared

    func panelWillShow() { ollama.refreshStatus() }

    func results(for query: String) -> [ResultItem] {
        if case .ask(let question)? = AIQuery.parse(query) {
            return [askItem(question)]
        }
        // Transforms are suggestions mixed into normal results — hide them when Ollama is down.
        guard ollama.status != .unavailable else { return [] }
        if let t = AIQuery.parse(query).flatMap({ if case .transform(let t) = $0 { return t } else { return nil } }) {
            return [transformItem(t, score: 880)]
        }
        guard query.count >= 2 else { return [] }
        return Transform.Kind.allCases.compactMap { kind in
            let best = ([kind.title] + kind.keywords).compactMap { FuzzyMatcher.score(query, $0) }.max()
            guard let best, best >= 200 else { return nil }
            return transformItem(Transform(kind: kind), score: best * 0.85)
        }
    }

    /// True when the query explicitly targets the model — used to warm it up while the user types.
    static func wantsModel(_ query: String) -> Bool {
        AIQuery.parse(query) != nil
    }

    // MARK: - Items

    private func askItem(_ question: String) -> ResultItem {
        let icon = Icons.tile("sparkles", .systemPurple)
        guard !question.isEmpty else {
            return ResultItem(title: "Ask AI…", subtitle: "Type a question after ?", icon: .image(icon),
                              actionHint: "", score: 10_000, perform: { _ in .refresh })
        }
        let subtitle = ollama.status == .unavailable
            ? "Ollama isn't running — ↩ to retry"
            : "Ask \(ollama.model)"
        let request = AIRequest(title: question, icon: icon, system: Self.askSystemPrompt(),
                                prompt: question, maxTokens: 768, rawCopy: false)
        return ResultItem(title: question, subtitle: subtitle, icon: .image(icon), actionHint: "Ask",
                          score: 10_000, perform: { _ in .ai(request) })
    }

    private func transformItem(_ t: Transform, score: Double) -> ResultItem {
        let icon = Icons.tile(Self.symbol(t.kind), .systemPurple)
        let (text, preview) = currentClipboard()
        let fail: (String) -> ResultItem = { msg in
            ResultItem(title: t.title, subtitle: msg, icon: .image(icon), actionHint: "",
                       score: score, perform: { _ in NSSound.beep(); return .refresh })
        }
        if text.isEmpty { return fail("Copy some text first — this works on the clipboard") }
        if text.count > Self.maxClipboardChars {
            return fail("Clipboard text is too long (\(text.count) characters, max \(Self.maxClipboardChars))")
        }
        let request = AIRequest(
            title: t.title, icon: icon, system: Transform.systemPrompt,
            prompt: t.prompt(for: text, fallbackLanguage: Self.systemLanguage),
            maxTokens: min(2048, text.count / 2 + 256), // ~4 chars/token, with room to grow
            rawCopy: true)
        return ResultItem(title: t.title, subtitle: "Clipboard: " + preview, icon: .image(icon),
                          actionHint: "Run", score: score, perform: { _ in .ai(request) })
    }

    // MARK: - Helpers

    private func currentClipboard() -> (text: String, preview: String) {
        let count = NSPasteboard.general.changeCount
        if let clip, clip.changeCount == count { return (clip.text, clip.preview) }
        let text = clipboardText()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let entry = (count, text, Self.preview(text))
        clip = entry
        return (entry.1, entry.2)
    }

    private static func askSystemPrompt() -> String {
        let today = Date().formatted(date: .complete, time: .omitted)
        return """
            You answer quick questions typed into a Mac launcher. Today is \(today). \
            Be correct and brief: at most three short sentences, or one code block plus one sentence. \
            No preamble. Prefer macOS commands and tools. If you're not sure, say so.
            """
    }

    static var systemLanguage: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "English"
    }

    private static func preview(_ s: String) -> String {
        let head = s.prefix(200).split(whereSeparator: \.isNewline).joined(separator: " ")
        return head.count > 70 || s.count > 200 ? String(head.prefix(70)) + "…" : head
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

/// What the answer view needs to run one model request.
struct AIRequest {
    let title: String
    let icon: NSImage
    let system: String
    let prompt: String
    let maxTokens: Int
    /// Transforms copy the result verbatim; answers copy just the code when there's a single block.
    let rawCopy: Bool
}
