import Foundation

public enum NumberFormat {
    // NumberFormatter is costly to create; keep one per configuration.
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

    /// Human-readable result: grouping separators, trimmed trailing zeros,
    /// scientific notation only for very large/small magnitudes.
    public static func display(_ v: Double, maxFractionDigits: Int = 10) -> String {
        if v == 0 { return "0" }
        let mag = abs(v)
        if mag >= 1e15 || mag < 1e-9 { return String(format: "%.6g", v) }
        return formatter(maxFractionDigits, plain: false).string(from: NSNumber(value: v)) ?? String(v)
    }

    /// Plain machine-friendly form for the clipboard (no grouping, "." decimal).
    public static func plain(_ v: Double, maxFractionDigits: Int = 10) -> String {
        let mag = abs(v)
        if mag != 0 && (mag >= 1e15 || mag < 1e-9) { return String(format: "%.10g", v) }
        return formatter(maxFractionDigits, plain: true).string(from: NSNumber(value: v)) ?? String(v)
    }

    /// Money: 2 decimals normally, more for tiny amounts so they don't show as 0.00.
    public static func moneyDigits(_ v: Double) -> Int {
        let mag = abs(v)
        if mag == 0 || mag >= 1 { return 2 }
        return min(8, max(2, Int((-log10(mag)).rounded(.down)) + 3))
    }
}
