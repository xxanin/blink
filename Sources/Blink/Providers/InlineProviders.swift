import AppKit
import BlinkCore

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
            score: ResultItem.topScore,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

final class CurrencyProvider: Provider {
    private let store = RatesStore.shared

    // Recognises queries before the first rates download completes.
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
                               icon: .image(icon), actionHint: "", score: ResultItem.topScore,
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
            score: ResultItem.topScore,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

final class CommandProvider: Provider {
    var openSettings: () -> Void = {}

    private struct Command {
        let title: String
        let keywords: [String]
        var triggers: [String] = []
        let symbol: String
        let color: NSColor
        let hint: String
        let run: () -> ResultItem.Outcome
    }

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

    // Slightly below apps with an equal match.
    private static let scoreFactor = 0.9

    func results(for query: String) -> [ResultItem] {
        guard !query.isEmpty else { return [] }
        return commands.compactMap { c in
            let scores = ([c.title] + c.keywords).compactMap { FuzzyMatcher.score(query, $0) }
            guard let best = scores.max() else { return nil }
            let score = c.triggers.contains(query.lowercased()) ? ResultItem.topScore : best * Self.scoreFactor
            return ResultItem(title: c.title, subtitle: nil, icon: .image(Icons.tile(c.symbol, c.color)),
                              actionHint: c.hint, score: score, id: c.title, perform: { _ in c.run() })
        }
    }
}

final class UnitProvider: Provider {
    func results(for query: String) -> [ResultItem] {
        guard let q = UnitQuery.parse(query) else { return [] }
        let value = q.result
        let digits = Self.fractionDigits(value)
        let shown = NumberFormat.display(value, maxFractionDigits: digits)
        let copied = NumberFormat.plain(value, maxFractionDigits: digits)
        return [ResultItem(
            title: "\(shown) \(q.to.label)",
            subtitle: "\(NumberFormat.display(q.amount)) \(q.from.label) = \(shown) \(q.to.label)",
            icon: .image(Icons.tile("ruler.fill", .systemBlue)),
            actionHint: "Copy",
            score: ResultItem.topScore,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }

    private static func fractionDigits(_ value: Double) -> Int {
        if abs(value) >= 100 { return 2 }
        if abs(value) >= 1 { return 4 }
        return max(4, NumberFormat.moneyDigits(value) + 2)
    }
}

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
            score: ResultItem.topScore,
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
        let seconds = tz.secondsFromGMT(for: d)
        let hours = abs(seconds) / 3600, minutes = abs(seconds) % 3600 / 60
        return "UTC" + (seconds < 0 ? "−" : "+") + String(hours) + (minutes > 0 ? String(format: ":%02d", minutes) : "")
    }
}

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
            score: ResultItem.topScore,
            prominent: true,
            perform: { _ in Pasteboard.copy(copied); return .hide }
        )]
    }
}

final class WebAddressProvider: Provider {
    private static let score = 9_000.0

    func results(for query: String) -> [ResultItem] {
        guard let url = WebAddress.url(from: query) else { return [] }
        return [ResultItem(
            title: "Open \(query.trimmingCharacters(in: .whitespaces))",
            subtitle: url.absoluteString,
            icon: .image(Icons.tile("safari.fill", .systemBlue)),
            actionHint: "Open · ⇧↩ Copy",
            score: Self.score,
            perform: { copy in
                if copy { Pasteboard.copy(url.absoluteString) } else { NSWorkspace.shared.open(url) }
                return .hide
            }
        )]
    }
}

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
