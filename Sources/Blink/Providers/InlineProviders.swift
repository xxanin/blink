import AppKit
import BlinkCore

/// "2+2*3" → 8. Shown as the top result; Enter copies it.
final class CalculatorProvider: Provider {
    func results(for query: String) -> [ResultItem] {
        guard let v = Calculator.evaluateIfExpression(query) else { return [] }
        let shown = NumberFormat.display(v)
        let copied = NumberFormat.plain(v)
        return [ResultItem(
            title: shown,
            subtitle: query.trimmingCharacters(in: .whitespaces),
            icon: .image(Icons.tile("plus.forwardslash.minus", .systemOrange)),
            actionHint: "Copy",
            score: 10_000,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

/// "100 usd to eur" → 92.31 EUR, using cached daily rates.
final class CurrencyProvider: Provider {
    private let store = RatesStore.shared

    /// Used to recognise queries before the first rates download completes.
    private static let commonCodes: Set<String> = [
        "USD", "EUR", "GBP", "JPY", "CNY", "CHF", "CAD", "AUD", "NZD", "SEK", "NOK", "DKK", "PLN",
        "CZK", "HUF", "RUB", "UAH", "TRY", "INR", "KRW", "BRL", "MXN", "ILS", "KZT", "GEL", "AED",
    ]

    func panelWillShow() { store.refreshIfStale() }

    func results(for query: String) -> [ResultItem] {
        let known = store.rates.isEmpty ? Self.commonCodes : store.codes
        guard let q = CurrencyQuery.parse(query, known: known, defaultTarget: Settings.defaultCurrency)
        else { return [] }

        let icon = Icons.tile("dollarsign.arrow.circlepath", .systemGreen)
        guard let value = store.convert(q.amount, from: q.from, to: q.to) else {
            return [ResultItem(title: "Exchange rates not loaded yet", subtitle: "Check your connection",
                               icon: .image(icon), actionHint: "", score: 10_000,
                               perform: { _ in .refresh })]
        }

        let digits = NumberFormat.moneyDigits(value)
        let shown = NumberFormat.display(value, maxFractionDigits: digits)
        let copied = NumberFormat.plain(value, maxFractionDigits: digits)
        var subtitle = "\(NumberFormat.display(q.amount)) \(q.from) = \(shown) \(q.to)"
        if let updated = store.updated {
            subtitle += " · rates of \(updated.formatted(date: .abbreviated, time: .omitted))"
        }
        return [ResultItem(
            title: "\(shown) \(q.to)",
            subtitle: subtitle,
            icon: .image(icon),
            actionHint: "Copy",
            score: 10_000,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

/// A few built-in commands so the app is controllable without a menu bar icon.
final class CommandProvider: Provider {
    var openSettings: () -> Void = {}

    private struct Command {
        let title: String
        let keywords: [String]
        /// Typing exactly this puts the command first (the prefixes: "kill", "k", "f").
        var triggers: [String] = []
        let symbol: String
        let color: NSColor
        let hint: String
        let run: () -> ResultItem.Outcome
    }

    // Icons are drawn per result rather than kept here, so they follow light/dark changes.
    private lazy var commands: [Command] = [
        Command(title: "Kill Process", keywords: ["kill", "force quit", "process", "terminate"],
                triggers: ["kill", "k"], symbol: "xmark.octagon.fill", color: .systemRed, hint: "Choose Process",
                run: { .setQuery("kill ") }),
        Command(title: "Search Files", keywords: ["files", "folders", "find", "documents"],
                triggers: ["f"], symbol: "folder.fill", color: .systemBlue, hint: "Search",
                run: { .setQuery("f ") }),
        Command(title: "Find Port", keywords: ["port", "listening", "localhost", "server", "tcp"],
                triggers: ["port"], symbol: "network", color: .systemTeal, hint: "Choose Port",
                run: { .setQuery("port ") }),
        Command(title: "Define Word", keywords: ["define", "dictionary", "meaning", "word"],
                triggers: ["define", "def"], symbol: "character.book.closed.fill", color: .systemBrown,
                hint: "Look Up", run: { .setQuery("define ") }),
        Command(title: "Pick Color", keywords: ["color", "colour", "picker", "eyedropper", "hex"],
                symbol: "eyedropper", color: .systemPink, hint: "Pick",
                run: { DispatchQueue.main.async { ColorPicker.pick() }; return .hide }),
        Command(title: "Blink Settings", keywords: ["settings", "preferences", "hotkey", "currency"],
                symbol: "gearshape.fill", color: .systemGray, hint: "Open",
                run: { [weak self] in self?.openSettings(); return .hide }),
        Command(title: "Quit Blink", keywords: ["quit", "exit"],
                symbol: "power", color: .systemGray, hint: "Quit",
                run: { NSApp.terminate(nil); return .hide }),
    ]

    func results(for query: String) -> [ResultItem] {
        guard !query.isEmpty else { return [] }
        return commands.compactMap { c in
            let scores = ([c.title] + c.keywords).compactMap { FuzzyMatcher.score(query, $0) }
            guard let best = scores.max() else { return nil }
            // Slightly below apps with an equal match, unless the prefix itself was typed.
            let score = c.triggers.contains(query.lowercased()) ? 10_000 : best * 0.9
            return ResultItem(title: c.title, subtitle: nil, icon: .image(Icons.tile(c.symbol, c.color)),
                              actionHint: c.hint, score: score, id: c.title, perform: { _ in c.run() })
        }
    }
}

/// "5 km to mi" → 3.11 mi. Enter copies the number.
final class UnitProvider: Provider {
    func results(for query: String) -> [ResultItem] {
        guard let q = UnitQuery.parse(query) else { return [] }
        let value = q.result
        let digits = abs(value) >= 100 ? 2 : abs(value) >= 1 ? 4 : max(4, NumberFormat.moneyDigits(value) + 2)
        let shown = NumberFormat.display(value, maxFractionDigits: digits)
        let copied = NumberFormat.plain(value, maxFractionDigits: digits)
        return [ResultItem(
            title: "\(shown) \(q.to.label)",
            subtitle: "\(NumberFormat.display(q.amount)) \(q.from.label) = \(shown) \(q.to.label)",
            icon: .image(Icons.tile("ruler.fill", .systemBlue)),
            actionHint: "Copy",
            score: 10_000,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

/// "time in tokyo", "15:00 nyc to warsaw". Enter copies the time.
final class TimeZoneProvider: Provider {
    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f
    }()

    func results(for query: String) -> [ResultItem] {
        guard let q = TimeQuery.parse(query) else { return [] }
        let to = time(q.date, in: q.to.tz)
        var subtitle: String
        if q.explicitTime {
            let from = time(q.date, in: q.from.tz)
            subtitle = "\(from) \(q.from.name) = \(to) \(q.to.name) · \(day(q.date, in: q.to.tz))"
            if day(q.date, in: q.to.tz) != day(q.date, in: q.from.tz) {
                subtitle += " (\(day(q.date, in: q.from.tz)) in \(q.from.name))"
            }
        } else {
            subtitle = "\(day(q.date, in: q.to.tz)) · \(Self.utcOffset(q.to.tz, at: q.date)) · \(q.offsetDescription)"
        }
        return [ResultItem(
            title: "\(to) \(q.to.name)",
            subtitle: subtitle,
            icon: .image(Icons.tile("clock.fill", .systemIndigo)),
            actionHint: "Copy",
            score: 10_000,
            prominent: true,
            perform: { _ in Pasteboard.copy(to); return .hide }
        )]
    }

    private func time(_ d: Date, in tz: TimeZone) -> String {
        timeFormatter.timeZone = tz
        return timeFormatter.string(from: d)
    }

    private func day(_ d: Date, in tz: TimeZone) -> String {
        dayFormatter.timeZone = tz
        return dayFormatter.string(from: d)
    }

    static func utcOffset(_ tz: TimeZone, at d: Date) -> String {
        let secs = tz.secondsFromGMT(for: d)
        let h = abs(secs) / 3600, m = abs(secs) % 3600 / 60
        return "UTC" + (secs < 0 ? "−" : "+") + String(h) + (m > 0 ? String(format: ":%02d", m) : "")
    }
}

/// "next friday", "in 3 weeks", "days until christmas". Enter copies the date or the count.
final class DateProvider: Provider {
    private let fullDay: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .none
        return f
    }()

    private let shortDay: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMdyyyy")
        return f
    }()

    private let relative: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.dateTimeStyle = .named
        return f
    }()

    func results(for query: String) -> [ResultItem] {
        let now = Date()
        guard let q = DateQuery.parse(query, now: now) else { return [] }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let title: String, subtitle: String, copied: String
        switch q {
        case .date(let d, let hasTime):
            if hasTime {
                title = d.formatted(date: .complete, time: .shortened)
                subtitle = relative.localizedString(for: d, relativeTo: now)
            } else {
                title = fullDay.string(from: d)
                let days = cal.dateComponents([.day], from: today, to: d).day ?? 0
                subtitle = days == 0 ? "today" : relative.localizedString(from: DateComponents(day: days))
            }
            copied = title
        case .span(let from, let to, let unit):
            let (count, text) = DateQuery.describe(from: from, to: to, unit: unit)
            title = text
            subtitle = "\(shortDay.string(from: from)) → \(shortDay.string(from: to))"
            copied = String(count)
        }
        return [ResultItem(
            title: title,
            subtitle: subtitle,
            icon: .image(Icons.tile("calendar", .systemRed)),
            actionHint: "Copy",
            score: 10_000,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

/// A typed web address opens directly instead of going through web search.
final class WebAddressProvider: Provider {
    func results(for query: String) -> [ResultItem] {
        guard let url = WebAddress.url(from: query) else { return [] }
        return [ResultItem(
            title: "Open \(query.trimmingCharacters(in: .whitespaces))",
            subtitle: url.absoluteString,
            icon: .image(Icons.tile("safari.fill", .systemBlue)),
            actionHint: "Open · ⇧↩ Copy",
            score: 9_000,
            perform: { copy in
                if copy { Pasteboard.copy(url.absoluteString) } else { NSWorkspace.shared.open(url) }
                return .hide
            }
        )]
    }
}

/// "Pick Color": the system magnifier; the clicked color is copied as hex.
enum ColorPicker {
    private static var sampler: NSColorSampler?

    static func pick() {
        let s = NSColorSampler()
        sampler = s
        s.show { color in
            sampler = nil
            guard let c = color?.usingColorSpace(.sRGB) else { return }
            let hex = [c.redComponent, c.greenComponent, c.blueComponent]
                .map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
            Pasteboard.copy("#" + hex)
        }
    }
}
