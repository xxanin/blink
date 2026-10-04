import AppKit

/// `Blink.app/Contents/MacOS/Blink --selftest` — exercises the real providers headlessly
/// (app index, process list, live rates) and prints timings. Handy for debugging.
enum SelfTest {
    static func run() -> Never {
        Settings.registerDefaults()
        let apps = AppProvider()
        let rates = RatesStore.shared
        rates.loadCache()
        rates.refreshIfStale()

        // Let the background index and rate fetch finish.
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, rates.rates.isEmpty || apps.results(for: "a").isEmpty {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        let providers: [(String, Provider)] = [
            ("apps", apps), ("calc", CalculatorProvider()), ("currency", CurrencyProvider()),
            ("units", UnitProvider()), ("time", TimeZoneProvider()), ("system", SystemProvider()),
            ("commands", CommandProvider()),
        ]
        print("missing symbols: \(SystemProvider.missingSymbols())")
        for q in ["saf", "term", "2+2*3", "100 usd to eur", "50€", "5 km to mi", "100 f", "2 gb mb", "10 pounds",
                  "time in tokyo", "15:00 nyc to warsaw", "9pm in la", "wifi", "dark mode", "lock", "full disk",
                  "restart", "kil", "set"] {
            let t = Date()
            let items = providers.flatMap { $0.1.results(for: q) }.sorted { $0.score > $1.score }
            let ms = Date().timeIntervalSince(t) * 1000
            let top = items.prefix(3).map { $0.title + ($0.subtitle.map { " (\($0))" } ?? "") }
            print(String(format: "%-16@ %5.2fms  ", q as NSString, ms) + top.joined(separator: " | "))
        }

        let t = Date()
        let procs = ProcessProvider()
        let all = procs.results(for: "")
        print(String(format: "processes: %d listed in %.1fms; top: ", all.count, Date().timeIntervalSince(t) * 1000)
              + all.prefix(3).map(\.title).joined(separator: ", "))
        print("kill finder → " + (procs.results(for: "finder").first.map { "\($0.title) [\($0.subtitle ?? "")]" } ?? "none"))
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            let launcher = LauncherController()
            for (name, q) in [("empty", ""), ("apps", "s"), ("time", "15:00 nyc to warsaw"), ("system", "dark"), ("calc", "(12+30)*2.5"), ("currency", "100 usd to eur"), ("kill", "kill ")] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
                try? launcher.snapshotPNG(query: q)?.write(to: url)
                print("snapshot → \(url.path)")
            }
        }
        if CommandLine.arguments.contains("--ai") { aiTest() }
        print("rates: \(rates.rates.count) currencies, updated \(rates.updated.map { "\($0)" } ?? "never")")
        exit(0)
    }

    // MARK: - AI

    private static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private static func unloadModel() {
        Ollama.shared.resetWarmUpThrottle()
        var req = URLRequest(url: URL(string: Settings.ollamaHost + "/api/generate")!)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["model": Settings.aiModel, "keep_alive": 0])
        var finished = false
        URLSession.shared.dataTask(with: req) { _, _, _ in finished = true }.resume()
        spin(10) { finished }
        spin(1)
    }

    /// Types `query`, optionally waits (simulated typing), presses ↩ and times the answer.
    private static func run(_ launcher: LauncherController, _ query: String, typingDelay: Double,
                            snapshot: String?) {
        let t0 = Date()
        _ = launcher.snapshotPNG(query: query) // sets the query → triggers warm-up for AI queries
        spin(typingDelay)
        let t1 = Date()
        launcher.debugActivateFirst()
        var firstToken: Double?
        spin(120) {
            if firstToken == nil, !launcher.debugAnswerText.isEmpty { firstToken = Date().timeIntervalSince(t1) }
            return launcher.debugAnswerFinished
        }
        spin(0.1)
        let total = Date().timeIntervalSince(t1)
        print(String(format: "  %-34@ typed %.1fs → first token %@ after ↩, done %.1fs (since typing %.1fs)",
                     query as NSString, typingDelay,
                     firstToken.map { String(format: "%.2fs", $0) } ?? "–", total, Date().timeIntervalSince(t0)))
        let answer = launcher.debugAnswerText.trimmingCharacters(in: .whitespacesAndNewlines)
        print("    " + (answer.isEmpty ? "(no text)" : answer.replacingOccurrences(of: "\n", with: "\n    ")))
        if let snapshot, let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let url = URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent(snapshot)
            try? launcher.snapshotCurrentPNG()?.write(to: url)
        }
    }

    private static func aiTest() {
        let ollama = Ollama.shared
        ollama.refreshStatus()
        spin(2) { ollama.status != .unknown }
        print("ai: ollama \(ollama.status), model \(ollama.model)")
        guard ollama.status == .available else { return }

        let launcher = LauncherController()
        launcher.ai.clipboardText = {
            "hey team, i wanted to let you know that the deploy we was planning for tomorow will be postponed "
                + "untill next week because their is still some issues with the database migration"
        }

        print("cold (model unloaded, ↩ pressed immediately):")
        unloadModel()
        run(launcher, "? regex for an ipv4 address", typingDelay: 0, snapshot: nil)

        print("warm-up on '?' (model unloaded, 2.5s of typing before ↩):")
        unloadModel()
        run(launcher, "? jq select objects where key email exists", typingDelay: 2.5, snapshot: "ai-ask.png")

        print("already loaded:")
        run(launcher, "? how do I flush the dns cache on macos", typingDelay: 0.3, snapshot: nil)
        run(launcher, "fix", typingDelay: 0.3, snapshot: "ai-fix.png")
        run(launcher, "translate pl", typingDelay: 0.3, snapshot: nil)
        run(launcher, "summarize", typingDelay: 0.3, snapshot: nil)

        print("error path (missing model):")
        let saved = UserDefaults.standard.object(forKey: "aiModel")
        Settings.aiModel = "no-such-model:1b"
        run(launcher, "? hello", typingDelay: 0, snapshot: "ai-error.png")
        UserDefaults.standard.set(saved, forKey: "aiModel") // nil removes it again

        print("rows:")
        for q in ["?", "fi", "tr de", "translate", "safari"] {
            let titles = launcher.ai.results(for: q).map { "\($0.title) [\($0.subtitle ?? "")]" }
            print("  \(q) → \(titles)")
        }
    }
}
