import Foundation

/// The whole query must parse, so app names and other inline answers ("3pm london") never match.
public enum DateQuery: Equatable {
    case date(Date, hasTime: Bool)
    case span(from: Date, to: Date, unit: Unit)

    public enum Unit: String, CaseIterable {
        case minute, hour, day, week, month, year
        var component: Calendar.Component {
            switch self {
            case .minute: .minute
            case .hour: .hour
            case .day: .day
            case .week: .weekOfYear
            case .month: .month
            case .year: .year
            }
        }
    }

    public static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> DateQuery? {
        var parser = Parser(tokens: tokenize(input), now: now, cal: calendar)
        guard !parser.tokens.isEmpty, let query = parser.query(), parser.done else { return nil }
        return query
    }

    static func tokenize(_ input: String) -> [String] {
        var s = input.lowercased().replacingOccurrences(of: "?", with: "").replacingOccurrences(of: ",", with: " ")
            .replacingOccurrences(of: "’", with: "'")
        for filler in ["what's ", "what is ", "what day is ", "what date is ", "when is ", "how many ", "how long "]
        where s.hasPrefix(filler) { s.removeFirst(filler.count) }
        return s.split(separator: " ").flatMap { isISODate($0) ? [String($0)] : splittingSigns($0) }
    }

    static func isISODate(_ word: Substring) -> Bool {
        word.wholeMatch(of: /\d{4}-\d{1,2}-\d{1,2}/) != nil
    }

    private static func splittingSigns(_ word: Substring) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in word {
            if ch == "+" || ch == "-" {
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(ch))
            } else { current.append(ch) }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    private struct Amount {
        let count: Int
        let unit: Unit
    }

    private struct MonthDay {
        let month: Int
        let day: Int
    }

    private struct Parser {
        let tokens: [String]
        var i = 0
        let now: Date
        let cal: Calendar
        var today: Date { cal.startOfDay(for: now) }

        init(tokens: [String], now: Date, cal: Calendar) {
            self.tokens = tokens
            self.now = now
            self.cal = cal
        }

        var done: Bool { i == tokens.count }
        var peek: String? { i < tokens.count ? tokens[i] : nil }

        mutating func take(_ words: String...) -> String? {
            guard let t = peek, words.contains(t) else { return nil }
            i += 1
            return t
        }

        mutating func attempt<T>(_ body: (inout Parser) -> T?) -> T? {
            let saved = i
            if let v = body(&self) { return v }
            i = saved
            return nil
        }

        mutating func query() -> DateQuery? {
            if tokens.count == 1, Self.isLikelyStartOfOtherQuery(tokens[0]) { return nil }
            if let q = attempt({ $0.span() }), done { return q }
            if let q = attempt({ $0.offset() }), done { return q }
            if let d = attempt({ $0.date(future: true) }), done { return .date(d, hasTime: false) }
            return nil
        }

        mutating func span() -> DateQuery? {
            guard let unit = unit() else { return nil }
            if take("until", "till", "til", "to", "before") != nil {
                _ = take("it's", "its")
                guard let d = date(future: true) else { return nil }
                return .span(from: today, to: d, unit: unit)
            }
            if take("since", "from") != nil {
                guard let d = date(future: false) else { return nil }
                return .span(from: d, to: today, unit: unit)
            }
            if take("between", "from") != nil {
                guard let a = date(future: true), take("and", "to") != nil, let b = date(future: true) else { return nil }
                return .span(from: a, to: b, unit: unit)
            }
            return nil
        }

        mutating func offset() -> DateQuery? {
            if take("in") != nil {
                guard let amount = amount() else { return nil }
                return moved(now, by: amount.count, amount.unit)
            }
            if let amount = attempt({ $0.amount() }) {
                if take("ago") != nil { return moved(now, by: -amount.count, amount.unit) }
                if take("later") != nil { return moved(now, by: amount.count, amount.unit) }
                if take("from", "after") != nil {
                    if take("now") != nil { return moved(now, by: amount.count, amount.unit) }
                    guard let base = date(future: true) else { return nil }
                    return moved(base, by: amount.count, amount.unit)
                }
                if take("before") != nil {
                    guard let base = date(future: true) else { return nil }
                    return moved(base, by: -amount.count, amount.unit)
                }
                return nil
            }
            guard let d = date(future: true), let sign = take("+", "-", "plus", "minus"),
                  let amount = amount() else { return nil }
            let base = d == today && amount.unit.component.isClock ? now : d
            let isPlus = sign == "+" || sign == "plus"
            return moved(base, by: isPlus ? amount.count : -amount.count, amount.unit)
        }

        func moved(_ base: Date, by count: Int, _ unit: Unit) -> DateQuery? {
            let isClock = unit.component.isClock
            let start = isClock ? base : cal.startOfDay(for: base)
            guard let result = cal.date(byAdding: unit.component, value: count, to: start) else { return nil }
            return .date(result, hasTime: isClock)
        }

        mutating func amount() -> Amount? {
            guard let t = peek, let count = Self.number(t) else { return nil }
            i += 1
            guard let unit = unit() else { return nil }
            return Amount(count: count, unit: unit)
        }

        mutating func unit() -> Unit? {
            guard let t = peek else { return nil }
            let word = t.hasSuffix("s") && t.count > 3 ? String(t.dropLast()) : t
            let alias = ["min": "minute", "mins": "minute", "hr": "hour", "hrs": "hour", "wk": "week", "yr": "year"]
            guard let u = Unit(rawValue: alias[t] ?? word) else { return nil }
            i += 1
            return u
        }

        static let numberWords = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6,
                                  "seven": 7, "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12]

        static let maxAmount = 100_000

        static func number(_ t: String) -> Int? {
            if let n = Int(t), n >= 0, n < maxAmount { return n }
            return numberWords[t]
        }

        /// `future` picks the year for "dec 25" and the direction of a bare weekday.
        mutating func date(future: Bool) -> Date? {
            guard let t = peek else { return nil }
            switch t {
            case "today", "now":
                i += 1
                return today
            case "tomorrow":
                i += 1
                return cal.date(byAdding: .day, value: 1, to: today)
            case "yesterday":
                i += 1
                return cal.date(byAdding: .day, value: -1, to: today)
            case "next", "last", "this":
                return attempt { $0.relative() }
            default:
                break
            }
            if let d = attempt({ $0.holiday(future: future) }) { return d }
            if let w = Self.weekday(t) {
                i += 1
                return nextWeekday(w, after: today, forward: future, includeToday: true)
            }
            if DateQuery.isISODate(Substring(t)) {
                let parts = t.split(separator: "-").compactMap { Int($0) }
                i += 1
                return day(parts[0], parts[1], parts[2])
            }
            return attempt { $0.monthDay(future: future) }
        }

        mutating func relative() -> Date? {
            guard let which = take("next", "last", "this"), let t = peek else { return nil }
            let step = Self.step(for: which)
            if let w = Self.weekday(t) {
                i += 1
                if which == "this" { return nextWeekday(w, after: today, forward: true, includeToday: true) }
                return nextWeekday(w, after: today, forward: step > 0, includeToday: false)
            }
            let comps: [String: Calendar.Component] = ["week": .weekOfYear, "month": .month, "year": .year]
            guard let c = comps[t] else { return nil }
            i += 1
            return cal.date(byAdding: c, value: step, to: today)
        }

        static func step(for which: String) -> Int {
            if which == "next" { return 1 }
            if which == "last" { return -1 }
            return 0
        }

        mutating func monthDay(future: Bool) -> Date? {
            var month: Int?, dayNum: Int?
            if let t = peek, let m = Self.month(t) {
                month = m
                i += 1
                guard let t2 = peek, let d = Self.dayNumber(t2) else { return nil }
                dayNum = d
                i += 1
            } else if let t = peek, let d = Self.dayNumber(t) {
                dayNum = d
                i += 1
                _ = take("of")
                guard let t2 = peek, let m = Self.month(t2) else { return nil }
                month = m
                i += 1
            }
            guard let month, let dayNum else { return nil }
            if let t = peek, let y = Int(t), Self.yearRange.contains(y) {
                i += 1
                return day(y, month, dayNum)
            }
            return yearly(month, dayNum, future: future)
        }

        mutating func holiday(future: Bool) -> Date? {
            guard let t = peek else { return nil }
            if let holiday = Self.fixedHolidays[t] {
                i += 1
                if take("day", "eve") == "eve" { return yearly(holiday.month, holiday.day - 1, future: future) }
                return yearly(holiday.month, holiday.day, future: future)
            }
            if t == "new" {
                i += 1
                guard take("year", "year's", "years") != nil else { return nil }
                if take("day", "eve") == "eve" { return yearly(12, 31, future: future) }
                return yearly(1, 1, future: future)
            }
            return nil
        }

        func yearly(_ month: Int, _ d: Int, future: Bool) -> Date? {
            let year = cal.component(.year, from: today)
            guard let this = day(year, month, d) else { return nil }
            if future { return this >= today ? this : day(year + 1, month, d) }
            return this <= today ? this : day(year - 1, month, d)
        }

        func day(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            let c = DateComponents(year: y, month: m, day: d)
            guard c.isValidDate(in: cal) else { return nil }
            return cal.date(from: c)
        }

        func nextWeekday(_ weekday: Int, after start: Date, forward: Bool, includeToday: Bool) -> Date? {
            let current = cal.component(.weekday, from: start)
            var diff = forward ? (weekday - current + 7) % 7 : -((current - weekday + 7) % 7)
            if diff == 0, !includeToday { diff = forward ? 7 : -7 }
            return cal.date(byAdding: .day, value: diff, to: start)
        }

        static let yearRange = 1900...2200
        static let shortestFullWeekdayName = 6

        static let fixedHolidays: [String: MonthDay] = [
            "christmas": MonthDay(month: 12, day: 25), "xmas": MonthDay(month: 12, day: 25),
            "halloween": MonthDay(month: 10, day: 31),
            "valentine's": MonthDay(month: 2, day: 14), "valentines": MonthDay(month: 2, day: 14),
        ]

        static func isLikelyStartOfOtherQuery(_ word: String) -> Bool {
            if word == "now" { return true }
            return weekday(word) != nil && word.count < shortestFullWeekdayName
        }

        static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        static let monthNames = ["january", "february", "march", "april", "may", "june", "july", "august",
                                 "september", "october", "november", "december"]

        static func month(_ t: String) -> Int? {
            if let i = monthNames.firstIndex(of: t) { return i + 1 }
            if t == "sept" { return 9 }
            return months.firstIndex(of: t).map { $0 + 1 }
        }

        static func weekday(_ t: String) -> Int? {
            let names = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            let short = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            if let i = names.firstIndex(of: t) ?? short.firstIndex(of: t) { return i + 1 }
            return ["tues": 3, "thur": 5, "thurs": 5][t]
        }

        static func dayNumber(_ t: String) -> Int? {
            var s = Substring(t)
            for suffix in ["st", "nd", "rd", "th"] where s.hasSuffix(suffix) { s = s.dropLast(2); break }
            guard s.count <= 2, let n = Int(s), (1...31).contains(n) else { return nil }
            return n
        }
    }
}

private extension Calendar.Component {
    var isClock: Bool { self == .hour || self == .minute }
}

public extension DateQuery {
    static func describe(from: Date, to: Date, unit: Unit, calendar: Calendar = .current) -> (count: Int, text: String) {
        let a = calendar.startOfDay(for: from), b = calendar.startOfDay(for: to)
        let days = calendar.dateComponents([.day], from: a, to: b).day ?? 0
        func plural(_ n: Int, _ w: String) -> String { "\(n) \(w)\(abs(n) == 1 ? "" : "s")" }
        switch unit {
        case .day, .hour, .minute:
            return (days, plural(days, "day"))
        case .week:
            let w = days / 7, rest = days % 7
            return (w, rest == 0 ? plural(w, "week") : plural(w, "week") + ", " + plural(rest, "day"))
        case .month, .year:
            let c = calendar.dateComponents([unit.component, .day], from: a, to: b)
            let n = c.value(for: unit.component) ?? 0, rest = c.day ?? 0
            let text = rest == 0 ? plural(n, unit.rawValue) : plural(n, unit.rawValue) + ", " + plural(rest, "day")
            return (n, text)
        }
    }
}
