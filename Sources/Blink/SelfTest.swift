import AppKit

/// `Blink.app/Contents/MacOS/Blink --selftest` — exercises the real providers headlessly
/// (app index, process list, live rates) and prints timings. Handy for debugging.
enum SelfTest {
    static func run() -> Never {
        Settings.registerDefaults()
        if CommandLine.arguments.contains("--memtest") { memTest() }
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
            ("commands", CommandProvider()), ("dates", DateProvider()), ("url", WebAddressProvider()),
        ]
        print("missing symbols: \(SystemProvider.missingSymbols())")
        let iconStart = Date()
        let noIcon = SystemProvider.panesWithoutIcon()
        print(String(format: "panes without system icon (%.0fms): ", Date().timeIntervalSince(iconStart) * 1000)
              + noIcon.joined(separator: ", "))
        for q in ["saf", "term", "2+2*3", "100 usd to eur", "50€", "5 km to mi", "100 f", "2 gb mb", "10 pounds",
                  "time in tokyo", "15:00 nyc to warsaw", "9pm in la", "wifi", "dark mode", "lock", "full disk",
                  "restart", "kil", "set", "days until christmas", "in 3 weeks", "3 hours from now",
                  "github.com/x", "localhost:8080", "readme.md", "port", "color"] {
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
        let portStart = Date()
        let ports = PortProvider().results(for: "")
        print(String(format: "ports: %d in %.1fms: ", ports.count, Date().timeIntervalSince(portStart) * 1000)
              + ports.prefix(6).map { "\($0.title) [\($0.subtitle ?? "")]" }.joined(separator: " | "))
        let define = DefineProvider()
        for w in ["serendipity", "run", "xqzw"] {
            let t = Date()
            let rows = define.results(for: w)
            print(String(format: "define %@ %.1fms %d: ", w, Date().timeIntervalSince(t) * 1000, rows.count)
                  + rows.prefix(3).map { "\($0.title) [\($0.subtitle ?? "")]" }.joined(separator: " | "))
        }
        print("kill finder → " + (procs.results(for: "finder").first.map { "\($0.title) [\($0.subtitle ?? "")]" } ?? "none"))
        let fileStart = Date()
        let files = FileProvider()
        while files.indexedCount == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        print(String(format: "files: %d indexed in %.0fms", files.indexedCount ?? 0, Date().timeIntervalSince(fileStart) * 1000))
        for q in ["", "downloads", "q3report", "invoice 2025", "blink", "pdf", "screenshot"] {
            let t = Date()
            let rows = files.results(for: q).sorted { $0.score > $1.score }
            print(String(format: "f %@  %.1fms  %d matches  ", q, Date().timeIntervalSince(t) * 1000, rows.count)
                  + rows.prefix(3).map { "\($0.title) [\($0.subtitle ?? "")]" }.joined(separator: " | "))
        }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let dir = CommandLine.arguments[i + 1]
            let launcher = LauncherController()
            for (name, q) in [("empty", ""), ("apps", "s"), ("time", "15:00 nyc to warsaw"), ("system", "dark"), ("settings", "net"), ("calc", "(12+30)*2.5"), ("currency", "100 usd to eur"), ("kill", "kill ch"), ("ask", "? flush dns cache"), ("instruct", "> "), ("files", "f "), ("port", "port "), ("define", "define run"), ("date", "2 weeks after christmas"), ("url", "github.com")] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
                try? launcher.snapshotPNG(query: q)?.write(to: url)
                print("snapshot → \(url.path)")
            }
            let answer = "`ls` with flags:\n\n```sh\nls -la ~/Downloads\nfind . -name '*.pdf' | head\n```\n\nHidden files need `-a`."
            let url = URL(fileURLWithPath: dir).appendingPathComponent("answer.png")
            try? launcher.snapshotAnswerPNG(answer)?.write(to: url)
            print("snapshot → \(url.path)")
            let output = "Disk usage\n\n  Downloads   12.4 GB\n  Movies       8.1 GB\n  Library     31.7 GB\n\nTotal 52.2 GB · 3 folders over 5 GB"
            let outURL = URL(fileURLWithPath: dir).appendingPathComponent("output.png")
            try? launcher.snapshotOutputPNG(output)?.write(to: outURL)
            print("snapshot → \(outURL.path)")
            if case .document(let doc)? = DefineProvider().results(for: "run").first?.perform(false) {
                let defURL = URL(fileURLWithPath: dir).appendingPathComponent("define-page.png")
                try? launcher.snapshotDocumentPNG(doc)?.write(to: defURL)
                print("snapshot → \(defURL.path)")
            }
            if let image = ocrSample() {
                let t = Date()
                var done: String??
                Task { done = .some(await OCRProvider.recognize(image)) }
                while done == nil, Date().timeIntervalSince(t) < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                print(String(format: "ocr %.2fs: ", Date().timeIntervalSince(t)) + String(describing: done))
                let ocrURL = URL(fileURLWithPath: dir).appendingPathComponent("ocr.png")
                try? launcher.snapshotDocumentPNG(OCRProvider.document(image))?.write(to: ocrURL)
                print("snapshot → \(ocrURL.path)")
            }
        }
        if CommandLine.arguments.contains("--ai") { aiTest() }
        print("rates: \(rates.rates.count) currencies, updated \(rates.updated.map { "\($0)" } ?? "never")")
        exit(0)
    }

    /// A small "screenshot" with text in two languages, for the OCR snapshot.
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

    // MARK: - Memory

    /// `--memtest`: drives the real on-screen panel through typical use and prints the physical
    /// footprint (what Activity Monitor shows) while shown and after hiding.
    private static func memTest() -> Never {
        RatesStore.shared.loadCache()
        let launcher = LauncherController()
        spin(2) // app index
        func mb() -> String {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            _ = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            return String(format: "%.1f MB", Double(info.phys_footprint) / 1_048_576)
        }
        print("idle, never shown: \(mb())")
        let queries = ["s", "sa", "saf", "t", "te", "c", "a", "e", "o", "wifi", "dark", "2+2", "100 usd to eur",
                       "5 km to mi", "time in tokyo", "?", "fix", "kill ", "kill c", "settings", "p", "m"]
        for round in 1...3 {
            launcher.show()
            for q in queries {
                launcher.debugSetQuery(q)
                spin(0.05)
                for _ in 0..<12 { launcher.debugMoveSelection(1); spin(0.01) }
            }
            print("round \(round) shown: \(mb())")
            launcher.hide()
            spin(1.5)
            print("round \(round) hidden: \(mb())")
        }
        if let i = CommandLine.arguments.firstIndex(of: "--wait"), i + 1 < CommandLine.arguments.count,
           let seconds = Double(CommandLine.arguments[i + 1]) {
            print("pid \(getpid()), waiting \(seconds)s"); fflush(stdout)
            spin(seconds)
            print("after wait: \(mb())")
        }
        let t = Date()
        launcher.show()
        launcher.debugSetQuery("saf")
        print(String(format: "show + first query: %.1f ms", Date().timeIntervalSince(t) * 1000))
        exit(0)
    }

    // MARK: - AI

    private static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    private static func unloadModel() {
        LlamaServer.shared.resetWarmUpThrottle()
        var finished = false
        LlamaServer.shared.unload { finished = true }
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
        report(launcher, query, typingDelay: typingDelay, t0: t0, t1: t1, snapshot: snapshot)
    }

    /// ⇥ follow-up on the current answer.
    private static func followUp(_ launcher: LauncherController, _ text: String, snapshot: String?) {
        let t = Date()
        launcher.debugFollowUp(text)
        report(launcher, "  ↳ " + text, typingDelay: 0, t0: t, t1: t, snapshot: snapshot)
    }

    private static func report(_ launcher: LauncherController, _ label: String, typingDelay: Double,
                               t0: Date, t1: Date, snapshot: String?) {
        var firstToken: Double?
        spin(120) {
            if firstToken == nil, !launcher.debugAnswerText.isEmpty { firstToken = Date().timeIntervalSince(t1) }
            return launcher.debugAnswerFinished
        }
        spin(0.1)
        let total = Date().timeIntervalSince(t1)
        print(String(format: "  %-34@ typed %.1fs → first token %@ after ↩, done %.1fs (since typing %.1fs)",
                     label as NSString, typingDelay,
                     firstToken.map { String(format: "%.2fs", $0) } ?? "–", total, Date().timeIntervalSince(t0)))
        let answer = launcher.debugAnswerText.trimmingCharacters(in: .whitespacesAndNewlines)
        print("    " + (answer.isEmpty ? "(no text)" : answer.replacingOccurrences(of: "\n", with: "\n    ")))
        print("    [\(launcher.debugAnswerStatus)]")
        if launcher.debugAnswerStatus == "Failed" { print("    error: " + launcher.debugAnswerDisplayed.prefix(200)) }
        if let snapshot, let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            let url = URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent(snapshot)
            try? launcher.snapshotCurrentPNG()?.write(to: url)
        }
    }

    /// A fake screenshot: an error dialog's text, for the image transforms.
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

        // --ai-new-only: just the follow-up / image / instruction / fallback checks (saves free-tier quota).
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

        spin(30) // let the free-tier per-minute quota recover before the lookups (2 requests each)
        print("current information (Wikipedia lookup):")
        run(launcher, "? latest macos version", typingDelay: 0.3, snapshot: "ai-lookup.png")
        run(launcher, "? is swift 6.4 released", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? newest iphone model", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? who won the last f1 race", typingDelay: 0.3, snapshot: nil)
        run(launcher, "? show hidden files in finder", typingDelay: 0.3, snapshot: nil) // no lookup needed

        print("error path (missing model):")
        let key = local ? "aiModel" : "googleModel"
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.set("no-such-model-1b", forKey: key)
        run(launcher, "? hello", typingDelay: 0, snapshot: "ai-error.png")
        UserDefaults.standard.set(saved, forKey: key) // nil removes it again

        print("history (↑ in an empty field):")
        for row in launcher.debugHistoryRows().prefix(6) { print("  " + row.prefix(140)) }

        print("rows:")
        for q in ["?", "fi", "tr de", "translate", "safari"] {
            let titles = launcher.ai.results(for: q).map { "\($0.title) [\($0.subtitle ?? "")]" }
            print("  \(q) → \(titles)")
        }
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

        print("clipboard image:")
        let savedText = launcher.ai.clipboardText
        launcher.ai.clipboardText = { nil }
        launcher.ai.clipboardImage = { sampleScreenshot() }
        launcher.ai.resetClipboardCache()
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count,
           let jpeg = AIProvider.debugJPEG(sampleScreenshot()) {
            try? jpeg.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent("sent-image.jpg"))
        }
        print("  rows for 'fix': \(launcher.debugRows(for: "fix"))")
        run(launcher, "translate", typingDelay: 0.3, snapshot: nil)
        run(launcher, "explain", typingDelay: 0.3, snapshot: "ai-image.png")
        launcher.ai.clipboardText = savedText
        launcher.ai.clipboardImage = { nil }
        launcher.ai.resetClipboardCache()

        print("nothing matches → ask AI or search the web:")
        print("  \(launcher.debugRows(for: "how many weeks until christmas"))")
        _ = launcher.snapshotPNG(query: "how many weeks until christmas")
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            try? launcher.snapshotCurrentPNG()?.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent("fallback.png"))
        }
    }
}
