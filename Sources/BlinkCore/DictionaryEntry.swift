import Foundation

/// Splits the plain text of a macOS dictionary entry (DCSCopyTextDefinition) into senses:
/// "run | rən | verb … 1 move at a speed … : the dog ran … • run as a sport … 2 … noun 1 … ORIGIN …".
public struct DictionaryEntry: Equatable {
    public struct Sense: Equatable {
        public var partOfSpeech: String
        public var definition: String
        public var examples: [String] = []
        /// The "• …" refinements under a numbered sense.
        public var subsenses: [Sense] = []

        public var example: String? { examples.first }

        public init(partOfSpeech: String, definition: String, examples: [String] = [], subsenses: [Sense] = []) {
            self.partOfSpeech = partOfSpeech
            self.definition = definition
            self.examples = examples
            self.subsenses = subsenses
        }
    }

    public var pronunciation: String?
    public var senses: [Sense] = []
    public var origin: String?

    static let partsOfSpeech: Set<String> = [
        "noun", "verb", "adjective", "adverb", "pronoun", "preposition", "conjunction", "exclamation",
        "determiner", "abbreviation", "prefix", "suffix", "symbol", "predeterminer", "contraction",
    ]

    public static func parse(_ raw: String) -> DictionaryEntry {
        var entry = DictionaryEntry()
        var text = raw
        // Phrases and derivatives are left out; the origin is kept for the full view.
        for marker in [" PHRASES ", " PHRASAL VERBS ", " DERIVATIVES ", " USAGE "] {
            if let r = text.range(of: marker) { text = String(text[..<r.lowerBound]) }
        }
        if let r = text.range(of: " ORIGIN ") {
            entry.origin = text[r.upperBound...].trimmingCharacters(in: .whitespaces)
            text = String(text[..<r.lowerBound])
        }
        // "word syl·la·bles | pronunciation | body"
        let bars = text.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        var body = Substring(text)
        if bars.count == 3 {
            entry.pronunciation = bars[1].trimmingCharacters(in: .whitespaces)
            body = bars[2]
        }
        let words = body.split(separator: " ", omittingEmptySubsequences: true).map(String.init)

        // Walk the words: a part of speech starts a group, "1", "2"… in sequence start senses.
        var pos = ""
        var current: [String] = []
        var expected = 1
        func flush() {
            let s = current.joined(separator: " ")
            current = []
            guard let sense = Self.sense(s, pos: pos) else { return }
            entry.senses.append(sense)
        }
        var i = 0
        while i < words.count {
            let w = words[i]
            if partsOfSpeech.contains(w), current.isEmpty || startsGroup(words, at: i) {
                flush()
                pos = w
                expected = 1
                i += 1
                // "(runs) (, running …)" inflections right after the part of speech.
                while i < words.count, words[i].hasPrefix("(") {
                    var depth = 0
                    repeat {
                        depth += words[i].filter { $0 == "(" }.count - words[i].filter { $0 == ")" }.count
                        i += 1
                    } while depth > 0 && i < words.count
                }
                continue
            }
            if Int(w) == expected {
                flush()
                expected += 1
                i += 1
                continue
            }
            current.append(w)
            i += 1
        }
        flush()
        return entry
    }

    /// A part of speech starts a new group when the next sense starts at 1, or the previous sense
    /// clearly ended (after an example's full stop).
    private static func startsGroup(_ words: [String], at i: Int) -> Bool {
        var j = i + 1
        while j < words.count, words[j].hasPrefix("(") || words[j].hasPrefix("[") { j += 1 }
        if j < words.count, words[j] == "1" { return true }
        return i > 0 && words[i - 1].hasSuffix(".")
    }

    /// "[with object] move fast: the dog ran | she ran • run as a sport: …"
    /// → "move fast", examples ["the dog ran", "she ran"], one subsense.
    private static func sense(_ s: String, pos: String) -> Sense? {
        let parts = s.components(separatedBy: " • ")
        guard var main = part(parts[0], pos: pos) else { return nil }
        main.subsenses = parts.dropFirst().compactMap { part($0, pos: pos) }
        return main
    }

    private static func part(_ s: String, pos: String) -> Sense? {
        let text = dropLabels(s)
        var definition = text
        var examples: [String] = []
        if let colon = text.range(of: ": ") {
            definition = String(text[..<colon.lowerBound])
            examples = text[colon.upperBound...].components(separatedBy: " | ")
                .map { dropLabels($0).trimmingCharacters(in: CharacterSet(charactersIn: " .")) }
                .filter { !$0.isEmpty }
        }
        definition = definition.trimmingCharacters(in: CharacterSet(charactersIn: " .:"))
        guard !definition.isEmpty else { return nil }
        return Sense(partOfSpeech: pos, definition: definition, examples: examples)
    }

    /// Usage labels in front: "[no object, with adverbial] : text" → "text".
    private static func dropLabels(_ s: String) -> String {
        var out = s.trimmingCharacters(in: .whitespaces)
        while out.hasPrefix("["), let close = out.firstIndex(of: "]") {
            out = String(out[out.index(after: close)...]).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        }
        return out
    }
}
