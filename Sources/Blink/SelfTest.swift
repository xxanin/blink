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
        print("rates: \(rates.rates.count) currencies, updated \(rates.updated.map { "\($0)" } ?? "never")")
        exit(0)
    }
}
