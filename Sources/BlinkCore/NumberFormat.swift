import Foundation

public enum NumberFormat {
    // NumberFormatter is costly to create.
    nonisolated(unsafe) private static var cache: [String: NumberFormatter] = [:]
    private static let lock = NSLock()

    private static func formatter(_ digits: Int, plain: Bool) -> NumberFormatter {
        lock.lock(); defer { lock.unlock() }
        let key = "\(digits)-\(plain)"
        if let f = cache[key] { return f }
        let f = NumberFormatter()
        if plain { f.locale = Locale(identifier: "en_US_POSIX") }
        f.numberStyle = .decimal
        f.usesGroupingSeparator = !plain
        f.maximumFractionDigits = digits
        f.minimumFractionDigits = 0
        f.roundingMode = .halfEven
        cache[key] = f
        return f
    }

    private static let scientificAbove = 1e15
    private static let scientificBelow = 1e-9

    private static func needsScientific(_ magnitude: Double) -> Bool {
        magnitude >= scientificAbove || magnitude < scientificBelow
    }

    public static func display(_ v: Double, maxFractionDigits: Int = 10) -> String {
        if v == 0 { return "0" }
        if needsScientific(abs(v)) { return String(format: "%.6g", v) }
        return formatter(maxFractionDigits, plain: false).string(from: NSNumber(value: v)) ?? String(v)
    }

    public static func plain(_ v: Double, maxFractionDigits: Int = 10) -> String {
        let magnitude = abs(v)
        if magnitude != 0 && needsScientific(magnitude) { return String(format: "%.10g", v) }
        return formatter(maxFractionDigits, plain: true).string(from: NSNumber(value: v)) ?? String(v)
    }

    private static let centsDigits = 2
    private static let maxMoneyDigits = 8
    private static let tinyAmountExtraDigits = 3

    public static func moneyDigits(_ v: Double) -> Int {
        let magnitude = abs(v)
        if magnitude == 0 || magnitude >= 1 { return centsDigits }
        let leadingZeros = Int((-log10(magnitude)).rounded(.down))
        return min(maxMoneyDigits, max(centsDigits, leadingZeros + tinyAmountExtraDigits))
    }
}
