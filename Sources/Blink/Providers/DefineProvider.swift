import AppKit
import BlinkCore
import CoreServices

/// `define` mode: the word's senses from the macOS dictionary, one per row. ↩ opens the whole entry
/// in the answer view, ⇧↩ opens it in Dictionary.app.
final class DefineProvider: Provider {
    private var cache: (word: String, entry: DictionaryEntry?)?

    func panelDidHide() { cache = nil }

    func results(for query: String) -> [ResultItem] {
        let word = query.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else { return [] }
        let entry = lookup(word)
        let icon = Icons.tile("character.book.closed.fill", .systemBrown)
        guard let entry, !entry.senses.isEmpty else {
            return [ResultItem(title: "No definition for “\(word)”", subtitle: "Look it up in Dictionary",
                               icon: .image(icon), actionHint: "Open", score: 0,
                               perform: { _ in Self.openInDictionary(word); return .hide })]
        }
        let doc = Self.document(word, entry, icon: icon)
        return entry.senses.prefix(20).enumerated().map { i, sense in
            var parts = [sense.partOfSpeech].filter { !$0.isEmpty }
            if i == 0, let p = entry.pronunciation { parts.insert(p, at: 0) }
            if let e = sense.example { parts.append("“\(e)”") }
            return ResultItem(
                title: sense.definition,
                subtitle: parts.joined(separator: " · "),
                icon: .image(icon),
                actionHint: "Read · ⇧↩ Dictionary",
                score: 1000 - Double(i),
                perform: { alternate in
                    guard !alternate else { Self.openInDictionary(word); return .hide }
                    return .document(doc)
                }
            )
        }
    }

    private func lookup(_ word: String) -> DictionaryEntry? {
        if let cache, cache.word == word { return cache.entry }
        let raw = DCSCopyTextDefinition(nil, word as CFString, CFRange(location: 0, length: (word as NSString).length))?
            .takeRetainedValue() as String?
        let entry = raw.map(DictionaryEntry.parse)
        cache = (word, entry)
        return entry
    }

    static func openInDictionary(_ word: String) {
        let escaped = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
        if let url = URL(string: "dict://" + escaped) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Full entry

    private static func document(_ word: String, _ entry: DictionaryEntry, icon: NSImage) -> Document {
        Document(title: word, icon: icon, hint: "↩ Copy · ⇧↩ Dictionary · ⎋ Back",
                 alternate: { openInDictionary(word) },
                 load: { .init(body: page(entry), copy: plain(entry), status: "Dictionary") })
    }

    /// Pronunciation, then each part of speech with numbered senses: italic examples under each,
    /// refinements as bullets, the origin at the end.
    static func page(_ entry: DictionaryEntry) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = AnswerView.bodyFont
        let italic = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
        func style(indent: CGFloat, hanging: CGFloat = 0, before: CGFloat = 0, after: CGFloat = 2) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.firstLineHeadIndent = indent
            p.headIndent = indent + hanging
            p.tabStops = [NSTextTab(textAlignment: .left, location: indent + hanging)]
            p.lineSpacing = 2
            p.paragraphSpacingBefore = before
            p.paragraphSpacing = after
            return p
        }
        func line(_ s: String, _ font: NSFont, _ color: NSColor, _ p: NSParagraphStyle) {
            out.append(NSAttributedString(string: s + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: p]))
        }
        let examples = { (s: DictionaryEntry.Sense, indent: CGFloat) in
            guard !s.examples.isEmpty else { return }
            line(s.examples.prefix(3).joined(separator: " · "), italic, .secondaryLabelColor, style(indent: indent, after: 4))
        }

        if let p = entry.pronunciation { line("/\(p)/", body, .secondaryLabelColor, style(indent: 0, after: 4)) }
        var pos: String?
        var n = 0
        for sense in entry.senses {
            if sense.partOfSpeech != pos {
                pos = sense.partOfSpeech
                n = 0
                if let pos, !pos.isEmpty {
                    line(pos, .systemFont(ofSize: 13, weight: .semibold), .secondaryLabelColor,
                         style(indent: 0, before: out.length == 0 ? 0 : 10, after: 4))
                }
            }
            n += 1
            line("\(n)\t" + sense.definition, body, .labelColor, style(indent: 0, hanging: 22))
            examples(sense, 22)
            for sub in sense.subsenses {
                line("•\t" + sub.definition, body, .labelColor, style(indent: 22, hanging: 16))
                examples(sub, 38)
            }
        }
        if let origin = entry.origin {
            line("Origin", .systemFont(ofSize: 13, weight: .semibold), .secondaryLabelColor, style(indent: 0, before: 10, after: 4))
            line(origin, body, .secondaryLabelColor, style(indent: 0))
        }
        if out.length > 0 { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    /// What ↩ copies: the numbered definitions as plain text.
    static func plain(_ entry: DictionaryEntry) -> String {
        var lines: [String] = []
        var pos: String?
        var n = 0
        for s in entry.senses {
            if s.partOfSpeech != pos { pos = s.partOfSpeech; n = 0; lines.append(s.partOfSpeech) }
            n += 1
            lines.append("\(n). \(s.definition)")
        }
        return lines.joined(separator: "\n")
    }
}
