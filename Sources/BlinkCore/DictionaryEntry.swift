import Foundation

/// Input is DCSCopyTextDefinition plain text:
/// "run | rən | verb … 1 move at a speed … : the dog ran … • run as a sport … 2 … noun 1 … ORIGIN …".
public struct DictionaryEntry: Equatable {
    public struct Sense: Equatable {
        public var partOfSpeech: String
        public var definition: String
        public var examples: [String] = []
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
        for marker in [" PHRASES ", " PHRASAL VERBS ", " DERIVATIVES ", " USAGE "] {
            if let r = text.range(of: marker) { text = String(text[..<r.lowerBound]) }
        }
        if let r = text.range(of: " ORIGIN ") {
            entry.origin = text[r.upperBound...].trimmingCharacters(in: .whitespaces)
            text = String(text[..<r.lowerBound])
        }
        let bars = text.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        var body = Substring(text)
        if bars.count == 3 {
            entry.pronunciation = bars[1].trimmingCharacters(in: .whitespaces)
            body = bars[2]
        }
        let words = body.split(separator: " ", omittingEmptySubsequences: true).map(String.init)

        var pos = ""
        var current: [String] = []
        var expected = 1
        func flush() {
            let text = current.joined(separator: " ")
            current = []
            guard let sense = Self.sense(text, pos: pos) else { return }
            entry.senses.append(sense)
        }
        var i = 0
        while i < words.count {
            let word = words[i]
            if partsOfSpeech.contains(word), current.isEmpty || startsGroup(words, at: i) {
                flush()
                pos = word
                expected = 1
                i = skippingInflections(words, from: i + 1)
                continue
            }
            if Int(word) == expected {
                flush()
                expected += 1
                i += 1
                continue
            }
            current.append(word)
            i += 1
        }
        flush()
        return entry
    }

    private static func skippingInflections(_ words: [String], from start: Int) -> Int {
        var i = start
        while i < words.count, words[i].hasPrefix("(") {
            var depth = 0
            repeat {
                depth += words[i].filter { $0 == "(" }.count - words[i].filter { $0 == ")" }.count
                i += 1
            } while depth > 0 && i < words.count
        }
        return i
    }

    /// Part-of-speech words also appear inside definitions; only a following "1" or a previous
    /// full stop marks a new group.
    private static func startsGroup(_ words: [String], at i: Int) -> Bool {
        var j = i + 1
        while j < words.count, words[j].hasPrefix("(") || words[j].hasPrefix("[") { j += 1 }
        if j < words.count, words[j] == "1" { return true }
        return i > 0 && words[i - 1].hasSuffix(".")
    }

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

    private static func dropLabels(_ s: String) -> String {
        var out = s.trimmingCharacters(in: .whitespaces)
        while out.hasPrefix("["), let close = out.firstIndex(of: "]") {
            out = String(out[out.index(after: close)...]).trimmingCharacters(in: CharacterSet(charactersIn: " :"))
        }
        return out
    }
}
