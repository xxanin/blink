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
    func conv(_ s: String) -> (Double, String)? {
        UnitQuery.parse(s).map { ($0.result, $0.to.label) }
    }

    @Test func conversions() {
        #expect(abs((conv("5 km to mi")?.0 ?? .nan) - 3.10686) < 1e-4)
        #expect(abs((conv("100 c to f")?.0 ?? .nan) - 212) < 1e-9)
        #expect(abs((conv("-40 °C in °F")?.0 ?? .nan) - (-40)) < 1e-9)
        #expect(abs((conv("180cm in ft")?.0 ?? .nan) - 5.90551) < 1e-4)
        #expect(abs((conv("5 in to cm")?.0 ?? .nan) - 12.7) < 1e-9)
        #expect(abs((conv("2 gb mb")?.0 ?? .nan) - 2000) < 1e-9)
        #expect(abs((conv("3 days to hours")?.0 ?? .nan) - 72) < 1e-9)
        #expect(abs((conv("1 fl oz to ml")?.0 ?? .nan) - 29.5735) < 1e-3)
        #expect(abs((conv("2,5 kg to lb")?.0 ?? .nan) - 5.51156) < 1e-4)
    }

    @Test func defaultCounterpart() {
        #expect(conv("10 kg")?.1 == "lb")
        #expect(conv("5 in")?.1 == "cm")
        #expect(conv("100 km/h")?.1 == "mph")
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
        // Still streaming: unclosed fence is code.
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
        # blink: Watch movie
        # keywords: anime, show episode
        # icon: play.rectangle.fill Purple
        # mode: output

        echo hi
        """
        let h = ScriptHeader.parse(text, fileName: "select-movie")
        #expect(h.title == "Watch movie")
        #expect(h.keywords == ["anime", "show", "episode"])
        #expect(h.symbol == "play.rectangle.fill")
        #expect(h.color == "purple")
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
