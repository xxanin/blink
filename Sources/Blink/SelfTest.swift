import AppKit

enum SelfTest {
    private static let warmUpTimeout: TimeInterval = 8
    private static let ocrTimeout: TimeInterval = 30
    private static let answerTimeout: TimeInterval = 120
    private static let quotaRecovery: TimeInterval = 30
    private static let bytesPerMB = 1_048_576.0

    static func run() -> Never {
        Settings.registerDefaults()
        if CommandLine.arguments.contains("--memtest") { memTest() }
        let apps = AppProvider()
        let rates = RatesStore.shared
        rates.loadCache()
        rates.refreshIfStale()
        spin(warmUpTimeout, pollEvery: 0.05) { !rates.rates.isEmpty && !apps.results(for: "a").isEmpty }

        printQueryTimings(apps: apps)
        let procs = ProcessProvider()
        printProcesses(procs)
        printPorts()
        printDefinitions()
        print("kill finder → " + (procs.results(for: "finder").first.map(describe) ?? "none"))
        printFileSearch()
        if let dir = snapshotDir { writeSnapshots(to: dir) }
        if CommandLine.arguments.contains("--ai") { aiTest() }
        print("rates: \(rates.rates.count) currencies, updated \(rates.updated.map { "\($0)" } ?? "never")")
        exit(0)
    }

    private static var snapshotDir: String? {
        guard let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count
        else { return nil }
        return CommandLine.arguments[i + 1]
    }

    private static func snapshotURL(_ dir: String, _ name: String) -> URL {
        URL(fileURLWithPath: dir).appendingPathComponent(name)
    }

    private static func milliseconds(since start: Date) -> Double {
        Date().timeIntervalSince(start) * 1000
    }

    private static func describe(_ item: ResultItem) -> String {
        "\(item.title) [\(item.subtitle ?? "")]"
    }

    private static func printQueryTimings(apps: AppProvider) {
        let providers: [Provider] = [
            apps, CalculatorProvider(), CurrencyProvider(), UnitProvider(), TimeZoneProvider(), SystemProvider(),
            CommandProvider(), DateProvider(), WebAddressProvider(),
        ]
        print("missing symbols: \(SystemProvider.missingSymbols())")
        let iconStart = Date()
        let noIcon = SystemProvider.panesWithoutIcon()
        print(String(format: "panes without system icon (%.0fms): ", milliseconds(since: iconStart))
              + noIcon.joined(separator: ", "))
        for q in ["saf", "term", "2+2*3", "100 usd to eur", "50€", "5 km to mi", "100 f", "2 gb mb", "10 pounds",
                  "time in tokyo", "15:00 nyc to warsaw", "9pm in la", "wifi", "dark mode", "lock", "full disk",
                  "restart", "kil", "set", "days until christmas", "in 3 weeks", "3 hours from now",
                  "github.com/x", "localhost:8080", "readme.md", "port", "color"] {
            let start = Date()
            let items = providers.flatMap { $0.results(for: q) }.sorted { $0.score > $1.score }
            let ms = milliseconds(since: start)
            let top = items.prefix(3).map { $0.title + ($0.subtitle.map { " (\($0))" } ?? "") }
            print(String(format: "%-16@ %5.2fms  ", q as NSString, ms) + top.joined(separator: " | "))
        }
    }

    private static func printProcesses(_ procs: ProcessProvider) {
        let start = Date()
        let all = procs.results(for: "")
        print(String(format: "processes: %d listed in %.1fms; top: ", all.count, milliseconds(since: start))
              + all.prefix(3).map(\.title).joined(separator: ", "))
    }

    private static func printPorts() {
        let start = Date()
        let ports = PortProvider().results(for: "")
        print(String(format: "ports: %d in %.1fms: ", ports.count, milliseconds(since: start))
              + ports.prefix(6).map(describe).joined(separator: " | "))
    }

    private static func printDefinitions() {
        let define = DefineProvider()
        for word in ["serendipity", "run", "xqzw"] {
            let start = Date()
            let rows = define.results(for: word)
            print(String(format: "define %@ %.1fms %d: ", word, milliseconds(since: start), rows.count)
                  + rows.prefix(3).map(describe).joined(separator: " | "))
        }
    }

    private static func printFileSearch() {
        let start = Date()
        let files = FileProvider()
        while files.indexedCount == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        print(String(format: "files: %d indexed in %.0fms", files.indexedCount ?? 0, milliseconds(since: start)))
        for q in ["", "downloads", "q3report", "invoice 2025", "blink", "pdf", "screenshot"] {
            let queryStart = Date()
            let rows = files.results(for: q).sorted { $0.score > $1.score }
            print(String(format: "f %@  %.1fms  %d matches  ", q, milliseconds(since: queryStart), rows.count)
                  + rows.prefix(3).map(describe).joined(separator: " | "))
        }
    }

    private static func writeSnapshots(to dir: String) {
        let launcher = LauncherController()
        for (name, q) in [("empty", ""), ("apps", "s"), ("time", "15:00 nyc to warsaw"), ("system", "dark"), ("settings", "net"), ("calc", "(12+30)*2.5"), ("currency", "100 usd to eur"), ("kill", "kill ch"), ("ask", "? flush dns cache"), ("instruct", "> "), ("files", "f "), ("port", "port "), ("define", "define run"), ("date", "2 weeks after christmas"), ("url", "github.com")] {
            write(launcher.snapshotPNG(query: q), to: snapshotURL(dir, "\(name).png"))
        }
        let answer = "`ls` with flags:\n\n```sh\nls -la ~/Downloads\nfind . -name '*.pdf' | head\n```\n\nHidden files need `-a`."
        write(launcher.snapshotAnswerPNG(answer), to: snapshotURL(dir, "answer.png"))
        let output = "Disk usage\n\n  Downloads   12.4 GB\n  Movies       8.1 GB\n  Library     31.7 GB\n\nTotal 52.2 GB · 3 folders over 5 GB"
        write(launcher.snapshotOutputPNG(output), to: snapshotURL(dir, "output.png"))
        if case .document(let doc)? = DefineProvider().results(for: "run").first?.perform(false) {
            write(launcher.snapshotDocumentPNG(doc), to: snapshotURL(dir, "define-page.png"))
        }
        if let image = ocrSample() {
            printOCR(image)
            write(launcher.snapshotDocumentPNG(OCRProvider.document(image)), to: snapshotURL(dir, "ocr.png"))
        }
    }

    private static func write(_ png: Data?, to url: URL) {
        try? png?.write(to: url)
        print("snapshot → \(url.path)")
    }

    private static func printOCR(_ image: CGImage) {
        let start = Date()
        var done: String??
        Task { done = .some(await OCRProvider.recognize(image)) }
        while done == nil, Date().timeIntervalSince(start) < ocrTimeout {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        print(String(format: "ocr %.2fs: ", Date().timeIntervalSince(start)) + String(describing: done))
    }

    private static func ocrSample() -> CGImage? {
        let size = NSSize(width: 900, height: 260)
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let font = NSFont.systemFont(ofSize: 34)
            let lines = ["Invoice #4821 — due 2026-12-24", "Total: 1,250.00 EUR", "Дякую за швидку відповідь!"]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: NSPoint(x: 30, y: 190 - CGFloat(i) * 70),
                                        withAttributes: [.font: font, .foregroundColor: NSColor.black])
            }
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private static func memoryFootprint() -> String {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return String(format: "%.1f MB", Double(info.phys_footprint) / bytesPerMB)
    }

    private static func memTest() -> Never {
        RatesStore.shared.loadCache()
        let launcher = LauncherController()
        spin(2)
        print("idle, never shown: \(memoryFootprint())")
        let queries = ["s", "sa", "saf", "t", "te", "c", "a", "e", "o", "wifi", "dark", "2+2", "100 usd to eur",
                       "5 km to mi", "time in tokyo", "?", "fix", "kill ", "kill c", "settings", "p", "m"]
        for round in 1...3 {
            launcher.show()
            for q in queries {
                launcher.debugSetQuery(q)
                spin(0.05)
                for _ in 0..<12 { launcher.debugMoveSelection(1); spin(0.01) }
            }
            print("round \(round) shown: \(memoryFootprint())")
            launcher.hide()
            spin(1.5)
            print("round \(round) hidden: \(memoryFootprint())")
        }
        if let i = CommandLine.arguments.firstIndex(of: "--wait"), i + 1 < CommandLine.arguments.count,
           let seconds = Double(CommandLine.arguments[i + 1]) {
            print("pid \(getpid()), waiting \(seconds)s"); fflush(stdout)
            spin(seconds)
            print("after wait: \(memoryFootprint())")
        }
        let start = Date()
        launcher.show()
        launcher.debugSetQuery("saf")
        print(String(format: "show + first query: %.1f ms", milliseconds(since: start)))
        exit(0)
    }

    private static func spin(_ seconds: Double, pollEvery interval: Double = 0.01, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(interval)) }
    }

    private static func unloadModel() {
        LlamaServer.shared.resetWarmUpThrottle()
        var finished = false
        LlamaServer.shared.unload { finished = true }
        spin(10) { finished }
        spin(1)
    }

    private static func run(_ launcher: LauncherController, _ query: String, typingDelay: Double,
                            snapshot: String?) {
        let typingStart = Date()
        _ = launcher.snapshotPNG(query: query) // setting the query warms up the model for AI queries
        spin(typingDelay)
        let returnPressed = Date()
        launcher.debugActivateFirst()
        report(launcher, query, typingDelay: typingDelay, typingStart: typingStart, returnPressed: returnPressed,
               snapshot: snapshot)
    }

    private static func followUp(_ launcher: LauncherController, _ text: String, snapshot: String?) {
        let start = Date()
        launcher.debugFollowUp(text)
        report(launcher, "  ↳ " + text, typingDelay: 0, typingStart: start, returnPressed: start, snapshot: snapshot)
    }

    private static func report(_ launcher: LauncherController, _ label: String, typingDelay: Double,
                               typingStart: Date, returnPressed: Date, snapshot: String?) {
        var firstToken: Double?
        spin(answerTimeout) {
            if firstToken == nil, !launcher.debugAnswerText.isEmpty {
                firstToken = Date().timeIntervalSince(returnPressed)
            }
            return launcher.debugAnswerFinished
        }
        spin(0.1)
        let total = Date().timeIntervalSince(returnPressed)
        print(String(format: "  %-34@ typed %.1fs → first token %@ after ↩, done %.1fs (since typing %.1fs)",
                     label as NSString, typingDelay,
                     firstToken.map { String(format: "%.2fs", $0) } ?? "–", total, Date().timeIntervalSince(typingStart)))
        let answer = launcher.debugAnswerText.trimmingCharacters(in: .whitespacesAndNewlines)
        print("    " + (answer.isEmpty ? "(no text)" : answer.replacingOccurrences(of: "\n", with: "\n    ")))
        print("    [\(launcher.debugAnswerStatus)]")
        if launcher.debugAnswerStatus == "Failed" { print("    error: " + launcher.debugAnswerDisplayed.prefix(200)) }
        if let snapshot, let dir = snapshotDir {
            try? launcher.snapshotCurrentPNG()?.write(to: snapshotURL(dir, snapshot))
        }
    }

    private static func sampleScreenshot() -> NSImage {
        NSImage(size: NSSize(width: 520, height: 140), flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 22), .foregroundColor: NSColor.black]
            ("Fehler: Die Datei „Bericht.pdf“ konnte nicht geöffnet werden, weil Sie nicht die nötigen Zugriffsrechte haben." as NSString)
                .draw(in: rect.insetBy(dx: 16, dy: 16), withAttributes: attrs)
            return true
        }
    }

    private static func aiTest() {
        let backend = AI.backend
        backend.refreshStatus()
        spin(2) { backend.status != .unknown }
        print("ai: \(Settings.aiBackend) \(backend.status), model \(backend.model)")
        guard backend.status == .available else { return }

        let launcher = LauncherController()
        launcher.ai.clipboardText = {
            "hey team, i wanted to let you know that the deploy we was planning for tomorow will be postponed "
                + "untill next week because their is still some issues with the database migration"
        }

        // --ai-new-only skips the slow checks to save free-tier quota.
        if CommandLine.arguments.contains("--ai-new-only") { return newFeatures(launcher) }

        let local = Settings.aiBackend == .local
        if local {
            print("cold (model unloaded, ↩ pressed immediately):")
            unloadModel()
            run(launcher, "? regex for an ipv4 address", typingDelay: 0, snapshot: nil)

            print("warm-up on '?' (model unloaded, 2.5s of typing before ↩):")
            unloadModel()
        } else {
            print("first request (connection warmed up while typing):")
        }
        run(launcher, "? jq select objects where key email exists", typingDelay: 2.5, snapshot: "ai-ask.png")

        print(local ? "already loaded:" : "warm connection:")
        run(launcher, "? how do I flush the dns cache on macos", typingDelay: 0.3, snapshot: nil)
        run(launcher, "fix", typingDelay: 0.3, snapshot: "ai-fix.png")
        run(launcher, "translate pl", typingDelay: 0.3, snapshot: nil)
        run(launcher, "summarize", typingDelay: 0.3, snapshot: nil)

        newFeatures(launcher)

        spin(quotaRecovery) // each lookup is 2 requests; let the free-tier per-minute quota recover
        print("current information (Wikipedia lookup):")
        run(launcher, "? latest macos version", typingDelay: 0.3, snapshot: "ai-lookup.png")
        run(launcher, "? is swift 6.4 released", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? newest iphone model", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? who won the last f1 race", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? show hidden files in finder", typingDelay: 0.3, snapshot: nil)

        printErrorPath(launcher, local: local)

        print("history (↑ in an empty field):")
        for row in launcher.debugHistoryRows().prefix(6) { print("  " + row.prefix(140)) }

        print("rows:")
        for q in ["?", "fi", "tr de", "translate", "safari"] {
            let titles = launcher.ai.results(for: q).map(describe)
            print("  \(q) → \(titles)")
        }
    }

    private static func printErrorPath(_ launcher: LauncherController, local: Bool) {
        print("error path (missing model):")
        let key = local ? "aiModel" : "googleModel"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set("no-such-model-1b", forKey: key)
        run(launcher, "? hello", typingDelay: 0, snapshot: "ai-error.png")
        UserDefaults.standard.set(saved, forKey: key)
    }

    private static func newFeatures(_ launcher: LauncherController) {
        print("fix shows a diff; > applies any instruction:")
        run(launcher, "fix", typingDelay: 0.3, snapshot: "ai-fix-diff.png")
        run(launcher, "> make it a numbered list of facts", typingDelay: 0.3, snapshot: nil)

        run(launcher, "? zsh loop that renames every .jpeg in a folder to .jpg", typingDelay: 0.3, snapshot: "ai-code.png")

        print("follow-up:")
        run(launcher, "? how do I find files larger than 1GB", typingDelay: 0.3, snapshot: nil)
        followUp(launcher, "only in Downloads, sorted by size", snapshot: "ai-followup.png")
        run(launcher, "formal", typingDelay: 0.3, snapshot: nil)
        followUp(launcher, "shorter, one sentence", snapshot: nil)

        clipboardImageChecks(launcher)

        print("nothing matches → ask AI or search the web:")
        print("  \(launcher.debugRows(for: "how many weeks until christmas"))")
        _ = launcher.snapshotPNG(query: "how many weeks until christmas")
        if let dir = snapshotDir {
            try? launcher.snapshotCurrentPNG()?.write(to: snapshotURL(dir, "fallback.png"))
        }
    }

    private static func clipboardImageChecks(_ launcher: LauncherController) {
        print("clipboard image:")
        let savedText = launcher.ai.clipboardText
        launcher.ai.clipboardText = { nil }
        launcher.ai.clipboardImage = { sampleScreenshot() }
        launcher.ai.resetClipboardCache()
        if let dir = snapshotDir, let jpeg = AIProvider.debugJPEG(sampleScreenshot()) {
            try? jpeg.write(to: snapshotURL(dir, "sent-image.jpg"))
        }
        print("  rows for 'fix': \(launcher.debugRows(for: "fix"))")
        run(launcher, "translate", typingDelay: 0.3, snapshot: nil)
        run(launcher, "explain", typingDelay: 0.3, snapshot: "ai-image.png")
        launcher.ai.clipboardText = savedText
        launcher.ai.clipboardImage = { nil }
        launcher.ai.resetClipboardCache()
    }
}
