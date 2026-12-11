import Foundation
import Testing
@testable import BlinkCore

@Suite struct CalculatorTests {
    func eval(_ s: String) -> Double? { Calculator.evaluateIfExpression(s) }

    @Test func arithmetic() {
        #expect(eval("1+2*3") == 7)
        #expect(eval("(1+2)*3") == 9)
        #expect(eval("10/4") == 2.5)
        #expect(eval("2^3^2") == 512)
        #expect(eval("-2^2") == -4)
        #expect(eval("10 % 3") == 1)
        #expect(eval("5!") == 120)
        #expect(eval("2(3+4)") == 14)
        #expect(eval("3 x 4") == 12)
        #expect(eval("6 × 7") == 42)
        #expect(eval("1_000 * 2") == 2000)
        #expect(eval("1.5e3 + 1") == 1501)
    }

    @Test func functions() {
        #expect(eval("sqrt(16)") == 4)
        #expect(eval("max(1, 5, 3)") == 5)
        #expect(eval("round(3.14159, 2)") == 3.14)
        #expect(abs(eval("2pi")! - 6.283185307) < 1e-6)
    }

    @Test func notMath() {
        #expect(eval("safari") == nil)
        #expect(eval("xcode") == nil)
        #expect(eval("42") == nil)
        #expect(eval("-5") == nil)
        #expect(eval("pi") == nil)
        #expect(eval("1+") == nil)
        #expect(eval("1/0") == nil)
        #expect(eval("100 usd") == nil)
        #expect(eval("kill 123") == nil)
    }
}

@Suite struct CurrencyTests {
    let known: Set<String> = ["USD", "EUR", "GBP", "RUB", "JPY", "UAH", "TRY"]
    func parse(_ s: String, default d: String = "EUR") -> CurrencyQuery? {
        CurrencyQuery.parse(s, known: known, defaultTarget: d)
    }

    @Test func forms() {
        #expect(parse("100 usd to eur") == CurrencyQuery(amount: 100, from: "USD", to: "EUR"))
        #expect(parse("100$ in €") == CurrencyQuery(amount: 100, from: "USD", to: "EUR"))
        #expect(parse("$100 gbp") == CurrencyQuery(amount: 100, from: "USD", to: "GBP"))
        #expect(parse("€ 50") == CurrencyQuery(amount: 50, from: "EUR", to: "USD")) // default == from → USD
        #expect(parse("2,5 euro rub") == CurrencyQuery(amount: 2.5, from: "EUR", to: "RUB"))
        #expect(parse("1,000.50 dollars") == CurrencyQuery(amount: 1000.5, from: "USD", to: "EUR"))
        #expect(parse("1.000,50 eur usd") == CurrencyQuery(amount: 1000.5, from: "EUR", to: "USD"))
        #expect(parse("100usd->jpy") == nil) // "usd->jpy" is a single unknown word
        #expect(parse("100 usd -> jpy") == CurrencyQuery(amount: 100, from: "USD", to: "JPY"))
    }

    @Test func rejects() {
        #expect(parse("100") == nil)
        #expect(parse("safari") == nil)
        #expect(parse("100 usd to e") == nil)
        #expect(parse("100 abc") == nil)
        #expect(parse("1+2") == nil)
    }
}

@Suite struct FuzzyTests {
    @Test func ranking() {
        let s = FuzzyMatcher.score
        #expect(s("saf", "Safari")! > s("saf", "System Information Safe")!)
        #expect(s("vsc", "Visual Studio Code")! > 0)
        #expect(s("code", "Visual Studio Code") != nil)
        #expect(s("term", "Terminal")! > s("term", "Activity Monitor") ?? -1)
        #expect(s("zzz", "Safari") == nil)
        #expect(s("Safari", "Safari") == 1000)
        #expect(s("trans", "http://nas.local:9091/transmission/web/ transmission")!
            > s("trans", "https://www.linkedin.com/in/martin-ravens/ linkedin self")!)
    }
}

@Suite struct FormatTests {
    @Test func plain() {
        #expect(NumberFormat.plain(7) == "7")
        #expect(NumberFormat.plain(2.5) == "2.5")
        #expect(NumberFormat.plain(1234567.891) == "1234567.891")
        #expect(NumberFormat.moneyDigits(0.00123) == 5)
        #expect(NumberFormat.moneyDigits(12.3) == 2)
    }
}

@Suite struct UnitTests {
    func conv(_ s: String) -> (value: Double, label: String)? {
        UnitQuery.parse(s).map { ($0.result, $0.to.label) }
    }

    @Test func conversions() {
        #expect(abs((conv("5 km to mi")?.value ?? .nan) - 3.10686) < 1e-4)
        #expect(abs((conv("100 c to f")?.value ?? .nan) - 212) < 1e-9)
        #expect(abs((conv("-40 °C in °F")?.value ?? .nan) - (-40)) < 1e-9)
        #expect(abs((conv("180cm in ft")?.value ?? .nan) - 5.90551) < 1e-4)
        #expect(abs((conv("5 in to cm")?.value ?? .nan) - 12.7) < 1e-9)
        #expect(abs((conv("2 gb mb")?.value ?? .nan) - 2000) < 1e-9)
        #expect(abs((conv("3 days to hours")?.value ?? .nan) - 72) < 1e-9)
        #expect(abs((conv("1 fl oz to ml")?.value ?? .nan) - 29.5735) < 1e-3)
        #expect(abs((conv("2,5 kg to lb")?.value ?? .nan) - 5.51156) < 1e-4)
    }

    @Test func defaultCounterpart() {
        #expect(conv("10 kg")?.label == "lb")
        #expect(conv("5 in")?.label == "cm")
        #expect(conv("100 km/h")?.label == "mph")
    }

    @Test func rejects() {
        #expect(conv("5 km to kg") == nil)
        #expect(conv("100 usd to eur") == nil)
        #expect(conv("safari") == nil)
        #expect(conv("5") == nil)
        #expect(conv("1+2") == nil)
    }
}

@Suite struct TimeTests {
    // 2026-10-04 12:00 UTC; Warsaw is UTC+2 (CEST), New York UTC-4 (EDT), Tokyo UTC+9.
    let now = Date(timeIntervalSince1970: 1_791_201_600)
    let warsaw = TimeZone(identifier: "Europe/Warsaw")!

    func parse(_ s: String) -> TimeQuery? { TimeQuery.parse(s, now: now, local: warsaw) }

    func hm(_ q: TimeQuery?) -> String {
        guard let q else { return "nil" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = q.to.tz
        let c = cal.dateComponents([.hour, .minute], from: q.date)
        return String(format: "%02d:%02d", c.hour!, c.minute!)
    }

    @Test func currentTime() {
        let q = parse("time in tokyo")
        #expect(hm(q) == "21:00")
        #expect(q?.to.name == "Tokyo")
        #expect(q?.offsetDescription == "7 h ahead of Warsaw")
        #expect(hm(parse("tokyo time")) == "21:00")
        #expect(hm(parse("time in new york")) == "08:00")
        #expect(parse("time in nyc")?.to.name == "New York")
        #expect(parse("time pst")?.to.name == "PST")
    }

    @Test func conversions() {
        #expect(hm(parse("15:00 nyc to warsaw")) == "21:00")
        #expect(hm(parse("3pm new york")) == "21:00") // → local
        #expect(hm(parse("9am in tokyo")) == "16:00") // local 9:00 → Tokyo
        #expect(hm(parse("noon london to kyiv")) == "14:00")
        #expect(parse("15:00 nyc to warsaw")?.explicitTime == true)
    }

    @Test func rejects() {
        #expect(parse("tokyo") == nil)
        #expect(parse("time machine") == nil)
        #expect(parse("15:00") == nil)
        #expect(parse("5 km to mi") == nil)
        #expect(parse("13pm tokyo") == nil)
        #expect(parse("time") == nil)
    }
}

@Suite struct AIQueryTests {
    @Test func ask() {
        #expect(AIQuery.parse("? why is the sky blue") == .ask("why is the sky blue"))
        #expect(AIQuery.parse("?") == .ask(""))
        #expect(AIQuery.parse("  ?jq select") == .ask("jq select"))
    }

    @Test func transforms() {
        #expect(AIQuery.parse("fix") == .transform(Transform(kind: .fix)))
        #expect(AIQuery.parse("tldr") == .transform(Transform(kind: .summarize)))
        #expect(AIQuery.parse("translate") == .transform(Transform(kind: .translate)))
        #expect(AIQuery.parse("translate pl") == .transform(Transform(kind: .translate, language: "Polish")))
        #expect(AIQuery.parse("tr german") == .transform(Transform(kind: .translate, language: "German")))
        #expect(AIQuery.parse("tr") == nil)          // too short to mean translate on its own
        #expect(AIQuery.parse("fix my car") == nil)  // extra words → not a transform
        #expect(AIQuery.parse("safari") == nil)
        #expect(AIQuery.parse("tr 12") == nil)
        #expect(AIQuery.parse("> make it a list") == .instruct("make it a list"))
        #expect(AIQuery.parse(">") == .instruct(""))
    }

    @Test func titlesAndPrompts() {
        #expect(Transform(kind: .translate, language: "Polish").title == "Translate to Polish")
        let p = Transform(kind: .translate).prompt(for: "hello", fallbackLanguage: "Polish")
        #expect(p.contains("translate it to Polish"))
        #expect(p.hasSuffix("Text:\nhello"))
    }
}

@Suite struct WordDiffTests {
    @Test func marksChangedWords() {
        let d = WordDiff.diff("we was planning for thursday", "we were planning for Thursday")
        #expect(d == [.same("we "), .removed("was"), .added("were"), .same(" planning for "),
                      .removed("thursday"), .added("Thursday")])
    }

    @Test func punctuationIsSeparate() {
        #expect(WordDiff.diff("the migration", "the migration.") == [.same("the migration"), .added(".")])
        #expect(WordDiff.diff("dont go", "don't go") == [.removed("dont"), .added("don't"), .same(" go")])
    }

    @Test func identicalAndEmpty() {
        #expect(WordDiff.diff("same text", "same text") == [.same("same text")])
        #expect(WordDiff.diff("", "new") == [.added("new")])
        #expect(WordDiff.diff("a b c", "a b c", maxCells: 1) == nil)
    }
}

@Suite struct SearchEngineTests {
    @Test func buildsURLs() {
        let sp = SearchEngine.forTemplate("https://www.startpage.com/do/search?q=%s")
        #expect(sp.name == "Startpage")
        #expect(sp.url(for: "c++ & rust?")?.absoluteString == "https://www.startpage.com/do/search?q=c%2B%2B%20%26%20rust%3F")
        let custom = SearchEngine.forTemplate("https://www.search.example.org/?q=%s")
        #expect(custom.name == "search.example.org")
        #expect(SearchEngine(name: "x", template: "https://no-placeholder").url(for: "a") == nil)
    }
}

@Suite struct SearchDirectiveTests {
    @Test func holdsBackPossibleDirective() {
        #expect(SearchDirective.isPossible(""))
        #expect(SearchDirective.isPossible("SEA"))
        #expect(SearchDirective.isPossible("`SEARCH: mac"))
        #expect(!SearchDirective.isPossible("Sure"))
        #expect(!SearchDirective.isPossible("Press ⌘⇧."))
        #expect(!SearchDirective.isPossible("Search the web for it")) // case matters: normal prose passes through
    }

    @Test func parsesTitles() {
        #expect(SearchDirective.titles("SEARCH: macOS | macOS version history") == ["macOS", "macOS version history"])
        #expect(SearchDirective.titles("`SEARCH: Swift (programming language)`") == ["Swift (programming language)"])
        #expect(SearchDirective.titles("SEARCH: a | b | c") == ["a", "b"])
        #expect(SearchDirective.titles("SEARCH") == [])
        #expect(SearchDirective.titles("Canberra.") == nil)
        #expect(SearchDirective.titles("SEARCH: x\nmore text") == nil)
    }
}

@Suite struct AnswerTextTests {
    @Test func segments() {
        let s = "Use this:\n```bash\nlsof -i :8080\n```\nThen kill it."
        #expect(AnswerText.segments(s) == [.text("Use this:"), .code("lsof -i :8080"), .text("Then kill it.")])
        #expect(AnswerText.segments("```js\nconst a") == [.code("const a")])
    }

    @Test func copy() {
        #expect(AnswerText.copyText("```bash\njq '.[]'\n```") == "jq '.[]'")
        #expect(AnswerText.copyText("Run:\n```\nls\n```\nDone.") == "ls")
        #expect(AnswerText.copyText("Plain answer.") == "Plain answer.")
        #expect(AnswerText.copyText("A\n```\nx\n```\nB\n```\ny\n```") == "A\n\nx\n\nB\n\ny")
    }
}

@Suite struct ScriptHeaderTests {
    @Test func fullHeader() {
        let text = """
        #!/usr/bin/env bash
        # blink: Open project
        # keywords: code, repo editor
        # icon: folder.fill Blue
        # mode: output

        echo hi
        """
        let h = ScriptHeader.parse(text, fileName: "open-project")
        #expect(h.title == "Open project")
        #expect(h.keywords == ["code", "repo", "editor"])
        #expect(h.symbol == "folder.fill")
        #expect(h.color == "blue")
        #expect(h.mode == .output)
    }

    @Test func defaults() {
        let h = ScriptHeader.parse("#!/bin/sh\necho hi\n", fileName: "random-wall_paper.sh")
        #expect(h.title == "Random wall paper")
        #expect(h.keywords.isEmpty)
        #expect(h.symbol == nil)
        #expect(h.mode == .silent)
    }

    @Test func otherCommentStyles() {
        #expect(ScriptHeader.parse("// blink: From JS", fileName: "x.js").title == "From JS")
        #expect(ScriptHeader.parse("-- blink: From Lua", fileName: "x.lua").title == "From Lua")
        #expect(ScriptHeader.parse("# mode: loud", fileName: "x").mode == .silent)
        #expect(ScriptHeader.parse("# see: https://example.com", fileName: "x").title == "X")
        #expect(ScriptHeader.parse("echo '# blink: nope'", fileName: "x").title == "X")
    }
}

@Suite struct DateQueryTests {
    // Friday 2026-12-11 15:30 UTC.
    let now = Date(timeIntervalSince1970: 1_797_003_000)
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func day(_ s: String) -> String {
        guard case .date(let d, _)? = DateQuery.parse(s, now: now, calendar: cal) else { return "nil" }
        let c = cal.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    func span(_ s: String) -> String {
        guard case .span(let a, let b, let u)? = DateQuery.parse(s, now: now, calendar: cal) else { return "nil" }
        return DateQuery.describe(from: a, to: b, unit: u, calendar: cal).text
    }

    @Test func days() {
        #expect(day("today") == "2026-12-11")
        #expect(day("tomorrow") == "2026-12-12")
        #expect(day("next friday") == "2026-12-18")
        #expect(day("this friday") == "2026-12-11")
        #expect(day("last monday") == "2026-12-07")
        #expect(day("next month") == "2027-01-11")
        #expect(day("christmas") == "2026-12-25")
        #expect(day("new year") == "2027-01-01")
        #expect(day("dec 1") == "2027-12-01")
        #expect(day("25th of march 2027") == "2027-03-25")
        #expect(day("2026-02-28") == "2026-02-28")
    }

    @Test func offsets() {
        #expect(day("in 3 days") == "2026-12-14")
        #expect(day("in two weeks") == "2026-12-25")
        #expect(day("a week ago") == "2026-12-04")
        #expect(day("100 days from today") == "2027-03-21")
        #expect(day("2 weeks after christmas") == "2027-01-08")
        #expect(day("3 days before new year's eve") == "2026-12-28")
        #expect(day("today + 1 year") == "2027-12-11")
        #expect(day("christmas-2 days") == "2026-12-23")
        guard case .date(let d, true)? = DateQuery.parse("3 hours from now", now: now, calendar: cal) else {
            Issue.record("no time"); return
        }
        #expect(d.timeIntervalSince(now) == 3 * 3600)
    }

    @Test func spans() {
        #expect(span("days until christmas") == "14 days")
        #expect(span("how many days till xmas?") == "14 days")
        #expect(span("weeks until christmas") == "2 weeks")
        #expect(span("days since dec 1") == "10 days")
        #expect(span("days between jan 1 2026 and dec 25 2026") == "358 days")
        #expect(span("months until jul 4") == "6 months, 23 days")
    }

    @Test func notDates() {
        for s in ["safari", "now", "sun", "wed", "5 days", "3pm london", "1+1", "may", "march", "next", "in"] {
            #expect(DateQuery.parse(s, now: now, calendar: cal) == nil, "\(s)")
        }
    }
}

@Suite struct WebAddressTests {
    func url(_ s: String) -> String? { WebAddress.url(from: s)?.absoluteString }

    @Test func addresses() {
        #expect(url("github.com") == "https://github.com")
        #expect(url("github.com/foo/bar?x=1") == "https://github.com/foo/bar?x=1")
        #expect(url("http://example.org") == "http://example.org")
        #expect(url("localhost:3000") == "http://localhost:3000")
        #expect(url("192.168.1.1/admin") == "http://192.168.1.1/admin")
        #expect(url("www.example.zz") == "https://www.example.zz")
        #expect(url("docs.rs/serde") == "https://docs.rs/serde")
    }

    @Test func notAddresses() {
        for s in ["readme.md", "Safari.app", "main.py", "1.2.3.4", "3.14", "foo bar.com", "me@mail.com", "notes", "x.c"] {
            #expect(url(s) == nil, "\(s)")
        }
    }
}

@Suite struct DictionaryEntryTests {
    @Test func senses() {
        let raw = "run | rən | verb (runs) (, running | ˈrəniNG |) 1 [no object] move at a speed faster than a walk: the dog ran across the road | she ran. • run as a sport: I run every morning. 2 pass or cause to pass quickly: he ran his eye along the shelf. noun 1 an act of running: I go for a run every morning. ORIGIN Old English."
        let e = DictionaryEntry.parse(raw)
        #expect(e.pronunciation == "rən")
        #expect(e.senses.count == 3)
        #expect(e.senses[0] == .init(partOfSpeech: "verb", definition: "move at a speed faster than a walk",
                                     examples: ["the dog ran across the road", "she ran"],
                                     subsenses: [.init(partOfSpeech: "verb", definition: "run as a sport",
                                                       examples: ["I run every morning"])]))
        #expect(e.senses[1].definition == "pass or cause to pass quickly")
        #expect(e.senses[2].partOfSpeech == "noun")
        #expect(e.senses[2].definition == "an act of running")
        #expect(e.origin == "Old English.")
    }

    @Test func singleSense() {
        let e = DictionaryEntry.parse("serendipity ser·en·dip·i·ty | ˌserənˈdipədē | noun the occurrence of events by chance in a happy way: a fortunate stroke of serendipity. ORIGIN 1754.")
        #expect(e.senses == [.init(partOfSpeech: "noun", definition: "the occurrence of events by chance in a happy way",
                                   examples: ["a fortunate stroke of serendipity"])])
        #expect(e.origin == "1754.")
    }
}
