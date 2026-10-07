import Foundation

/// Word-level diff for showing what a "fix" changed.
public enum WordDiff {
    public enum Part: Equatable {
        case same(String)
        case removed(String)
        case added(String)
    }

    /// Diff of `old` → `new` by words (whitespace stays attached to the following word's run).
    /// nil when the texts are too long to diff cheaply.
    public static func diff(_ old: String, _ new: String, maxCells: Int = 4_000_000) -> [Part]? {
        let a = tokens(old), b = tokens(new)
        guard a.count * b.count <= maxCells else { return nil }
        // LCS table, filled from the end so the walk below goes forward.
        var lcs = [[Int32]](repeating: [Int32](repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                lcs[i][j] = a[i] == b[j] ? lcs[i + 1][j + 1] + 1 : max(lcs[i + 1][j], lcs[i][j + 1])
            }
        }
        var parts: [Part] = []
        func push(_ p: Part) {
            switch (parts.last, p) {
            case (.same(let x)?, .same(let y)): parts[parts.count - 1] = .same(x + y)
            case (.removed(let x)?, .removed(let y)): parts[parts.count - 1] = .removed(x + y)
            case (.added(let x)?, .added(let y)): parts[parts.count - 1] = .added(x + y)
            default: parts.append(p)
            }
        }
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, j < b.count, a[i] == b[j] {
                push(.same(a[i])); i += 1; j += 1
            } else if i < a.count, j == b.count || lcs[i + 1][j] >= lcs[i][j + 1] {
                push(.removed(a[i])); i += 1 // removals first: "~~was~~ were" reads better
            } else {
                push(.added(b[j])); j += 1
            }
        }
        return parts
    }

    /// "Hello, world." → ["Hello", ",", " ", "world", "."]: words, runs of whitespace, and each punctuation
    /// mark on its own — so adding a period doesn't mark the whole word as changed.
    static func tokens(_ s: String) -> [String] {
        enum Kind { case word, space, mark }
        func kind(_ ch: Character) -> Kind {
            ch.isWhitespace ? .space : ch.isLetter || ch.isNumber || ch == "'" || ch == "’" ? .word : .mark
        }
        var out: [String] = []
        var current = ""
        var currentKind = Kind.word
        for ch in s {
            let k = kind(ch)
            if !current.isEmpty, k != currentKind || k == .mark { out.append(current); current = "" }
            current.append(ch)
            currentKind = k
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// Web search URL templates; `%s` is replaced by the query.
public struct SearchEngine: Equatable, Sendable {
    public let name: String
    public let template: String

    public init(name: String, template: String) {
        self.name = name
        self.template = template
    }

    public static let presets: [SearchEngine] = [
        SearchEngine(name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchEngine(name: "Startpage", template: "https://www.startpage.com/do/search?q=%s"),
        SearchEngine(name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        SearchEngine(name: "Bing", template: "https://www.bing.com/search?q=%s"),
        SearchEngine(name: "Kagi", template: "https://kagi.com/search?q=%s"),
        SearchEngine(name: "Ecosia", template: "https://www.ecosia.org/search?q=%s"),
        SearchEngine(name: "Brave", template: "https://search.brave.com/search?q=%s"),
    ]

    /// Preset with this template, or a custom engine named after its host ("search.example.org").
    public static func forTemplate(_ template: String) -> SearchEngine {
        if let preset = presets.first(where: { $0.template == template }) { return preset }
        let host = URL(string: template.replacingOccurrences(of: "%s", with: "q"))?.host ?? "Web"
        return SearchEngine(name: host.hasPrefix("www.") ? String(host.dropFirst(4)) : host, template: template)
    }

    public func url(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard template.contains("%s"),
              let q = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: "%s", with: q))
    }
}
