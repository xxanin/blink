import Foundation

/// AI queries: "? question" asks the model; transform keywords ("fix", "formal", "translate pl", …)
/// rewrite the selected or copied text; "> instruction" applies any instruction to it.
public enum AIQuery: Equatable {
    case ask(String)
    case transform(Transform)
    case instruct(String)

    public static func parse(_ input: String) -> AIQuery? {
        let s = input.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("?") {
            return .ask(String(s.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        if s.hasPrefix(">") {
            return .instruct(String(s.dropFirst()).trimmingCharacters(in: .whitespaces))
        }
        return Transform.parse(s).map(AIQuery.transform)
    }
}

public struct Transform: Equatable {
    public enum Kind: String, CaseIterable {
        case fix, formal, casual, shorter, summarize, explain, translate

        public var title: String {
            switch self {
            case .fix: return "Fix Grammar"
            case .formal: return "Make Formal"
            case .casual: return "Make Casual"
            case .shorter: return "Make Shorter"
            case .summarize: return "Summarize"
            case .explain: return "Explain"
            case .translate: return "Translate"
            }
        }

        public var keywords: [String] {
            switch self {
            case .fix: return ["fix", "grammar", "spelling", "proofread"]
            case .formal: return ["formal", "professional"]
            case .casual: return ["casual", "friendly"]
            case .shorter: return ["shorter", "shorten", "concise"]
            case .summarize: return ["summarize", "summary", "tldr"]
            case .explain: return ["explain"]
            case .translate: return ["translate", "tr"]
            }
        }
    }

    public let kind: Kind
    /// Target language for `.translate` (English name, e.g. "Polish"); nil = automatic.
    public let language: String?

    public init(kind: Kind, language: String? = nil) {
        self.kind = kind
        self.language = language
    }

    public var title: String {
        guard kind == .translate else { return kind.title }
        return "Translate to \(language ?? "English")"
    }

    /// Exact keyword match: "fix", "summary", "translate pl", "tr german".
    static func parse(_ s: String) -> Transform? {
        let words = s.lowercased().split(separator: " ").map(String.init)
        guard let first = words.first,
              let kind = Kind.allCases.first(where: { $0.keywords.contains(first) }) else { return nil }
        if kind == .translate {
            if words.count == 1 { return first == "tr" ? nil : Transform(kind: .translate) }
            guard words.count == 2, let lang = Languages.name(for: words[1]) else { return nil }
            return Transform(kind: .translate, language: lang)
        }
        return words.count == 1 ? Transform(kind: kind) : nil
    }

    public static let systemPrompt = """
        You are a text transformation tool. Output ONLY the resulting text — no preamble, \
        no quotes around it, no notes. Preserve line breaks, lists and formatting unless told otherwise.
        """

    /// - Parameter fallbackLanguage: used by automatic translation when the text is already English.
    public func instruction(fallbackLanguage: String) -> String {
        switch kind {
        case .fix: return "Fix grammar, spelling and punctuation. Keep the original language, tone and meaning."
        case .formal: return "Rewrite in a concise, professional tone. Keep the original language."
        case .casual: return "Rewrite in a friendly, casual tone. Keep the original language."
        case .shorter: return "Make this shorter and clearer while keeping all key information. Keep the original language."
        case .summarize: return "Summarize in one to three sentences, in the original language."
        case .explain: return "Explain what this text means in plain words, in a few sentences."
        case .translate:
            if let language { return "Translate to \(language)." }
            if fallbackLanguage == "English" { return "Translate to English." }
            return "Translate to English. If the text is already in English, translate it to \(fallbackLanguage)."
        }
    }

    public func prompt(for text: String, fallbackLanguage: String) -> String {
        "\(instruction(fallbackLanguage: fallbackLanguage))\n\nText:\n\(text)"
    }

    /// Instruction when the input is an image (a copied screenshot); nil for text-only transforms.
    public func imageInstruction(fallbackLanguage: String) -> String? {
        switch kind {
        case .explain: return "Explain what this image shows, in a few sentences. If it's an error or a dialog, say what it means and how to fix it."
        case .summarize: return "Summarize the text in this image in one to three sentences."
        case .translate:
            let target = language.map { "to \($0)" }
                ?? (fallbackLanguage == "English" ? "to English"
                    : "to English (or to \(fallbackLanguage) if it's already in English)")
            return "Translate all the text in this image \(target). Output only the translation."
        case .fix, .formal, .casual, .shorter: return nil
        }
    }

    /// For an image there's no text to keep the format of — just answer.
    public static let imageSystemPrompt = """
        You help with an image the user copied (usually a screenshot) on a Mac. Be correct and brief: \
        a few short sentences, macOS-specific when it matters. No preamble, no notes about the image quality.
        """
}

public enum Languages {
    private static let codes: [String: String] = [
        "en": "English", "pl": "Polish", "de": "German", "fr": "French", "es": "Spanish",
        "it": "Italian", "pt": "Portuguese", "nl": "Dutch", "uk": "Ukrainian", "ua": "Ukrainian",
        "ru": "Russian", "cs": "Czech", "sk": "Slovak", "sv": "Swedish", "no": "Norwegian",
        "da": "Danish", "fi": "Finnish", "tr": "Turkish", "ja": "Japanese", "jp": "Japanese",
        "zh": "Chinese", "cn": "Chinese", "ko": "Korean", "ar": "Arabic", "he": "Hebrew",
        "hi": "Hindi", "el": "Greek", "hu": "Hungarian", "ro": "Romanian", "bg": "Bulgarian",
        "be": "Belarusian", "ka": "Georgian", "lt": "Lithuanian", "lv": "Latvian", "et": "Estonian",
    ]

    /// "pl" → "Polish", "german" → "German", "esperanto" → "Esperanto"; nil for junk.
    public static func name(for word: String) -> String? {
        let w = word.lowercased()
        if let n = codes[w] { return n }
        guard w.count >= 3, w.allSatisfy(\.isLetter) else { return nil }
        return w.prefix(1).uppercased() + w.dropFirst()
    }
}

/// Helpers for model output: split fenced code blocks, decide what to copy.
public enum AnswerText {
    public enum Segment: Equatable {
        case text(String)
        case code(String)
    }

    /// Splits on ``` fences. An unclosed fence (still streaming) is treated as code.
    public static func segments(_ s: String) -> [Segment] {
        var out: [Segment] = []
        var inCode = false
        for (i, part) in s.components(separatedBy: "```").enumerated() {
            if i > 0 { inCode.toggle() }
            if inCode {
                // Drop the language tag line ("bash\n…").
                var body = Substring(part)
                if let nl = body.firstIndex(of: "\n"), !body[..<nl].contains(" ") {
                    body = body[body.index(after: nl)...]
                }
                let code = body.trimmingCharacters(in: .newlines)
                if !code.isEmpty { out.append(.code(code)) }
            } else if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out.append(.text(part.trimmingCharacters(in: .newlines)))
            }
        }
        return out
    }

    /// What ↩ copies: the code if the answer is a single code block (+ optional prose),
    /// otherwise the whole answer without fences.
    public static func copyText(_ s: String) -> String {
        let segs = segments(s)
        let codes = segs.compactMap { if case .code(let c) = $0 { return c } else { return nil } }
        if codes.count == 1 { return codes[0] }
        return segs.map {
            switch $0 {
            case .text(let t): return t
            case .code(let c): return c
            }
        }.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func hasSingleCodeBlock(_ s: String) -> Bool {
        segments(s).filter { if case .code = $0 { return true } else { return false } }.count == 1
    }
}

/// The ask prompt lets the model reply `SEARCH: <title> | <title>` instead of answering, when the answer
/// needs information newer than its training data. Blink then reads those Wikipedia articles and asks again.
public enum SearchDirective {
    static let marker = "SEARCH"

    /// True while a streamed reply could still turn out to be a directive — hold it back until it can't.
    public static func isPossible(_ reply: String) -> Bool {
        let s = trimmed(reply)
        return s.hasPrefix(marker) || marker.hasPrefix(s)
    }

    /// Article titles from a complete reply ("SEARCH: A | B" → ["A", "B"]); nil if it isn't a directive.
    /// A bare "SEARCH" gives an empty list (the caller falls back to the question).
    public static func titles(_ reply: String) -> [String]? {
        let s = trimmed(reply).trimmingCharacters(in: CharacterSet(charactersIn: "`").union(.whitespacesAndNewlines))
        guard s.hasPrefix(marker), !s.contains("\n") else { return nil }
        let rest = s.dropFirst(marker.count).drop { $0 == ":" || $0 == " " }
        let titles = rest.split(separator: "|")
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "`\"").union(.whitespaces)) }
            .filter { !$0.isEmpty }
        return Array(titles.prefix(2))
    }

    private static func trimmed(_ s: String) -> String {
        String(s.drop { $0.isWhitespace || $0 == "`" })
    }
}
