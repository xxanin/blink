import Foundation

/// Parses queries like "100 usd to eur", "100$ in €", "€50", "2,5 euro rub", "100 gbp".
public struct CurrencyQuery: Equatable {
    public var amount: Double
    public var from: String
    public var to: String

    public init(amount: Double, from: String, to: String) {
        self.amount = amount; self.from = from; self.to = to
    }

    static let symbols: [Character: String] = [
        "$": "USD", "€": "EUR", "£": "GBP", "¥": "JPY", "₽": "RUB", "₴": "UAH",
        "₹": "INR", "₩": "KRW", "₺": "TRY", "₪": "ILS", "₸": "KZT", "₿": "BTC",
    ]

    static let aliases: [String: String] = [
        "dollar": "USD", "dollars": "USD", "bucks": "USD", "usd$": "USD",
        "euro": "EUR", "euros": "EUR",
        "pound": "GBP", "pounds": "GBP", "quid": "GBP",
        "yen": "JPY", "yuan": "CNY", "rmb": "CNY",
        "ruble": "RUB", "rubles": "RUB", "rouble": "RUB", "roubles": "RUB", "руб": "RUB",
        "hryvnia": "UAH", "hryvnias": "UAH", "грн": "UAH",
        "rupee": "INR", "rupees": "INR", "won": "KRW", "lira": "TRY",
        "shekel": "ILS", "shekels": "ILS", "zloty": "PLN", "tenge": "KZT",
        "lari": "GEL", "dram": "AMD", "som": "KGS",
    ]

    static let connectors: Set<String> = ["to", "in", "into", "as", "=", ">", "->", "=>"]

    /// - Parameters:
    ///   - known: ISO codes the rate source supports (uppercase).
    ///   - defaultTarget: used when the query names only a source currency.
    public static func parse(_ input: String, known: Set<String>, defaultTarget: String) -> CurrencyQuery? {
        var s = Substring(input.trimmingCharacters(in: .whitespaces).lowercased())
        guard !s.isEmpty else { return nil }

        var codes: [String] = []
        if let first = s.first, let code = symbols[first] {
            codes.append(code)
            s = s.dropFirst().drop(while: { $0 == " " })
        }

        // Amount
        let numberChars = s.prefix(while: { $0.isNumber || $0 == "." || $0 == "," || $0 == "_" })
        guard numberChars.contains(where: \.isNumber), let amount = parseAmount(String(numberChars)) else { return nil }
        s = s.dropFirst(numberChars.count)

        // Remaining words; currency symbols become their own words ("100$" → "100", "$").
        var rest = ""
        for ch in s {
            if symbols[ch] != nil { rest += " \(ch) " } else { rest.append(ch) }
        }
        for word in rest.split(whereSeparator: { $0 == " " }) {
            let w = String(word)
            if connectors.contains(w) { continue }
            guard let code = resolve(w, known: known) else { return nil }
            codes.append(code)
        }

        guard (1...2).contains(codes.count) else { return nil }
        let from = codes[0]
        var to = codes.count == 2 ? codes[1] : defaultTarget.uppercased()
        if codes.count == 1, to == from { to = from == "USD" ? "EUR" : "USD" }
        guard known.contains(from), known.contains(to), from != to else { return nil }
        return CurrencyQuery(amount: amount, from: from, to: to)
    }

    static func resolve(_ word: String, known: Set<String>) -> String? {
        if word.count == 1, let c = symbols[word.first!] { return c }
        if let c = aliases[word] { return c }
        let upper = word.uppercased()
        if upper.count == 3, known.contains(upper) { return upper }
        return nil
    }

    /// Accepts "1,000.50", "1.000,50", "2,5", "1_000".
    static func parseAmount(_ raw: String) -> Double? {
        var s = raw.replacingOccurrences(of: "_", with: "")
        let hasDot = s.contains("."), hasComma = s.contains(",")
        if hasDot && hasComma {
            // Whichever separator comes last is the decimal one.
            if s.lastIndex(of: ",")! > s.lastIndex(of: ".")! {
                s = s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            } else {
                s = s.replacingOccurrences(of: ",", with: "")
            }
        } else if hasComma {
            let parts = s.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count == 2, parts[1].count <= 2 {
                s = s.replacingOccurrences(of: ",", with: ".") // decimal comma
            } else {
                s = s.replacingOccurrences(of: ",", with: "") // thousands
            }
        }
        return Double(s)
    }
}
