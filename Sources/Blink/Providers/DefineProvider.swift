import AppKit
import BlinkCore
import CoreServices

final class DefineProvider: Provider {
    private struct Lookup {
        let word: String
        let entry: DictionaryEntry?
    }

    private var cache: Lookup?
    private static let maxRows = 20
    private static let firstRowScore = 1000.0
    private static let maxExamples = 3
    private static let headingSize: CGFloat = 13
    private static let lineSpacing: CGFloat = 2
    private static let sectionGap: CGFloat = 10
    private static let headingGap: CGFloat = 4
    private static let senseIndent: CGFloat = 22
    private static let subsenseIndent: CGFloat = 16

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
        return entry.senses.prefix(Self.maxRows).enumerated().map { i, sense in
            var parts = [sense.partOfSpeech].filter { !$0.isEmpty }
            if i == 0, let pronunciation = entry.pronunciation { parts.insert(pronunciation, at: 0) }
            if let example = sense.example { parts.append("“\(example)”") }
            return ResultItem(
                title: sense.definition,
                subtitle: parts.joined(separator: " · "),
                icon: .image(icon),
                actionHint: "Read · ⇧↩ Dictionary",
                score: Self.firstRowScore - Double(i),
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
        cache = Lookup(word: word, entry: entry)
        return entry
    }

    static func openInDictionary(_ word: String) {
        let escaped = word.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? word
        if let url = URL(string: "dict://" + escaped) { NSWorkspace.shared.open(url) }
    }

    private static func document(_ word: String, _ entry: DictionaryEntry, icon: NSImage) -> Document {
        Document(title: word, icon: icon, hint: "↩ Copy · ⇧↩ Dictionary · ⎋ Back",
                 alternate: { openInDictionary(word) },
                 load: { .init(body: page(entry), copy: plain(entry), status: "Dictionary") })
    }

    static func page(_ entry: DictionaryEntry) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let body = AnswerView.bodyFont
        let italic = NSFontManager.shared.convert(body, toHaveTrait: .italicFontMask)
        let heading = NSFont.systemFont(ofSize: headingSize, weight: .semibold)
        func line(_ text: String, _ font: NSFont, _ color: NSColor, _ style: NSParagraphStyle) {
            out.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style]))
        }
        let examples = { (sense: DictionaryEntry.Sense, indent: CGFloat) in
            guard !sense.examples.isEmpty else { return }
            line(sense.examples.prefix(maxExamples).joined(separator: " · "), italic, .secondaryLabelColor,
                 paragraph(indent: indent, after: headingGap))
        }

        if let pronunciation = entry.pronunciation {
            line("/\(pronunciation)/", body, .secondaryLabelColor, paragraph(indent: 0, after: headingGap))
        }
        var partOfSpeech: String?
        var number = 0
        for sense in entry.senses {
            if sense.partOfSpeech != partOfSpeech {
                partOfSpeech = sense.partOfSpeech
                number = 0
                if let partOfSpeech, !partOfSpeech.isEmpty {
                    line(partOfSpeech, heading, .secondaryLabelColor,
                         paragraph(indent: 0, before: out.length == 0 ? 0 : sectionGap, after: headingGap))
                }
            }
            number += 1
            line("\(number)\t" + sense.definition, body, .labelColor, paragraph(indent: 0, hanging: senseIndent))
            examples(sense, senseIndent)
            for sub in sense.subsenses {
                line("•\t" + sub.definition, body, .labelColor, paragraph(indent: senseIndent, hanging: subsenseIndent))
                examples(sub, senseIndent + subsenseIndent)
            }
        }
        if let origin = entry.origin {
            line("Origin", heading, .secondaryLabelColor, paragraph(indent: 0, before: sectionGap, after: headingGap))
            line(origin, body, .secondaryLabelColor, paragraph(indent: 0))
        }
        if out.length > 0 { out.deleteCharacters(in: NSRange(location: out.length - 1, length: 1)) }
        return out
    }

    private static func paragraph(indent: CGFloat, hanging: CGFloat = 0, before: CGFloat = 0,
                                  after: CGFloat = 2) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = indent
        style.headIndent = indent + hanging
        style.tabStops = [NSTextTab(textAlignment: .left, location: indent + hanging)]
        style.lineSpacing = lineSpacing
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        return style
    }

    static func plain(_ entry: DictionaryEntry) -> String {
        var lines: [String] = []
        var partOfSpeech: String?
        var number = 0
        for sense in entry.senses {
            if sense.partOfSpeech != partOfSpeech {
                partOfSpeech = sense.partOfSpeech
                number = 0
                lines.append(sense.partOfSpeech)
            }
            number += 1
            lines.append("\(number). \(sense.definition)")
        }
        return lines.joined(separator: "\n")
    }
}
