import AppKit
import BlinkCore

/// Owns the panel, routes queries to providers and handles all keyboard interaction.
final class LauncherController: NSObject {
    let panel = LauncherPanel()

    private let field = SearchField()
    private let modeIcon = NSImageView()
    private var modeSymbol = ""
    private let chipView = ChipView()
    private var fieldAfterIcon: NSLayoutConstraint!
    private var fieldAfterChip: NSLayoutConstraint!
    /// "? ", "> " or "kill " typed at the start, shown as a chip; `query` puts it back in front of the text.
    private var chip: QueryPrefix?
    /// What was typed for the chip ("k" for kill), restored when ⌫ removes it.
    private var chipTrigger = ""
    private let divider = GlassPlate()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private var items: [ResultItem] = []
    private let answerView = AnswerView()
    private var shell: CardShell!
    private var isHiding = false

    // Answer mode: a model reply is shown instead of the result list.
    private var answering: AIRequest?
    private var answerTask: Task<Void, Never>?
    /// The answer view shows a Document (dictionary entry, OCR text) rather than a model reply.
    private var document: Document?
    private var answerDone = false
    private var resizePending = false
    /// ↑ in an empty field: browse earlier "?" answers.
    private var historyMode = false
    /// ⇥ on a finished answer: the field takes a follow-up instead of editing the query.
    private var followUp: (base: AIRequest, answer: String, query: String)?
    /// `Blink --menu` from a script: the list shows its options until one is picked or the panel closes.
    private var menu: (prompt: String, options: [String], reply: (String?) -> Void)?
    /// A script started from here: the panel stays up for a moment in case it opens a menu.
    private var running: (process: Process, script: Script)?
    private var runningTimeout: DispatchWorkItem?

    private let apps = AppProvider()
    private let processes = ProcessProvider()
    private let files = FileProvider()
    private let ports = PortProvider()
    private let define = DefineProvider()
    private let calculator = CalculatorProvider()
    private let currency = CurrencyProvider()
    private let units = UnitProvider()
    private let timeZones = TimeZoneProvider()
    private let dates = DateProvider()
    private let webAddress = WebAddressProvider()
    private let ocr = OCRProvider()
    private let system = SystemProvider()
    let commands = CommandProvider()
    let ai = AIProvider()
    private let scripts = ScriptProvider()
    /// What a plain query searches; `kill`, `f`, `port` and `define` go to their own provider.
    private var searchProviders: [Provider] {
        [ai, calculator, currency, units, timeZones, dates, webAddress, ocr, apps, scripts, system, commands]
    }
    private var providers: [Provider] { searchProviders + [processes, ports, define] }

    // Spotlight's bar. Blink's own shape, to switch back: width 680, height 58, corner radius 24.
    private static let width: CGFloat = 640
    private static let searchHeight: CGFloat = 57
    private static let cornerRadius: CGFloat = 28
    private static let rowHeight: CGFloat = 58
    private static let fieldFont = NSFont.systemFont(ofSize: 26, weight: .regular)
    private static let maxVisibleRows = 8
    private static let listPadding: CGFloat = 9.5
    private var anchor = NSPoint.zero // top-left of the panel on screen

    var onOpenSettings: () -> Void = {} {
        didSet { commands.openSettings = onOpenSettings }
    }

    override init() {
        super.init()
        buildUI()
        // Warm up formatters/symbol rendering so the first real keystroke is instant.
        _ = calculator.results(for: "1+1").first.map { ResultCell().configure($0) }
        _ = currency.results(for: "1 usd eur")
        _ = units.results(for: "1 km")
        _ = timeZones.results(for: "time in utc")
        _ = system.results(for: "wifi")

        let statusChanged = { [weak self] in
            // Refresh AI rows (status text / visibility) once the health check answers.
            guard let self, self.panel.isVisible, self.answering == nil else { return }
            self.update(keepSelection: true)
        }
        LlamaServer.shared.onStatusChange = statusChanged
        Gemini.shared.onStatusChange = statusChanged
    }

    // MARK: - Show / hide

    func toggle() {
        panel.isVisible && panel.isKeyWindow && !isHiding ? hide() : show()
    }

    func show() {
        if isHiding { finishHide() }
        // Before the panel takes focus: the selection belongs to the app underneath.
        let selection = Selection.read()
        providers.forEach { $0.panelWillShow() }
        ai.selection = selection
        historyMode = false
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            anchor = NSPoint(x: (vf.midX - Self.width / 2).rounded(), y: (vf.maxY - vf.height * 0.18).rounded())
        }
        setQuery("")
        update()
        shell.animateIn()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
        blendFieldEditor()
        InputSource.switchForPanel()
    }

    func hide(then completion: (() -> Void)? = nil) {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        InputSource.restore()
        panel.ignoresMouseEvents = true
        shell.animateOut { [weak self] in
            self?.finishHide()
            completion?()
        }
    }

    private func finishHide() {
        guard isHiding else { return }
        isHiding = false
        panel.ignoresMouseEvents = false
        exitAnswer()
        endMenu(nil)
        stopWaiting()
        panel.orderOut(nil)
        providers.forEach { $0.panelDidHide() }
        // show() starts from an empty query anyway; resetting now lets AppKit drop the row views
        // and shrink the window's backing store while hidden.
        setQuery("")
        answerView.clear()
        update()
    }

    // MARK: - Querying

    private func update(keepSelection: Bool = false) {
        let previous = table.selectedRow
        let query = self.query
        let killQuery = Self.killQuery(query)

        if let menu {
            items = menuItems(menu.options, matching: query.trimmingCharacters(in: .whitespaces))
        } else if running != nil {
            items = []
        } else if historyMode {
            items = historyItems(matching: query.trimmingCharacters(in: .whitespaces))
        } else if let killQuery {
            items = processes.results(for: killQuery)
        } else if chip == .files {
            files.refreshIfStale()
            items = files.results(for: field.stringValue)
                .map { Self.boosted($0, for: query) }
                .sorted { $0.score > $1.score }
            if items.count > 40 { items.removeLast(items.count - 40) }
        } else if chip == .port {
            items = ports.results(for: field.stringValue)
        } else if chip == .define {
            items = define.results(for: field.stringValue)
        } else {
            let q = query.trimmingCharacters(in: .whitespaces)
            items = searchProviders
                .flatMap { $0.results(for: q) }
                .map { Self.boosted($0, for: q) }
                .sorted { $0.score > $1.score }
            if items.count > 40 { items.removeLast(items.count - 40) }
            // Nothing matched: offer to ask the AI or search the web instead.
            if items.isEmpty, q.count >= 2 {
                items = [ai.fallbackItem(for: q), WebSearch.item(q)].compactMap { $0 }
            }
            // "?…" or an exact transform keyword: start loading the model while the user types.
            if AIProvider.wantsModel(q) { AI.backend.warmUp() }
        }
        setMode(currentMode(kill: killQuery != nil))

        table.reloadData()
        if !items.isEmpty {
            let row = keepSelection ? min(max(previous, 0), items.count - 1) : 0
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        resize()
    }

    private func currentMode(kill: Bool) -> Mode {
        if menu != nil { return .menu }
        if running != nil { return .running }
        if historyMode { return .history }
        switch chip {
        case .ask: return .ask
        case .instruct: return .instruct
        case .files: return .files
        case .port: return .port
        case .define: return .define
        case .kill, nil: return kill ? .kill : .search
        }
    }

    /// What you picked for this query before ranks higher (PickHistory).
    private static func boosted(_ item: ResultItem, for query: String) -> ResultItem {
        guard let id = item.id else { return item }
        var item = item
        item.score += PickHistory.shared.bonus(query, id: id)
        return item
    }

    /// ⇧ is the alternate-action modifier (⇧↩, ⇧-click, ⌘⇧1–9).
    private static var shiftHeld: Bool { NSEvent.modifierFlags.contains(.shift) }

    /// "kill chrome" → "chrome"; "kill " → "" (list everything).
    private static func killQuery(_ q: String) -> String? {
        guard q.lowercased().hasPrefix("kill ") else { return nil }
        return String(q.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }

    private func activate(row: Int, alternate: Bool) {
        guard items.indices.contains(row) else { return }
        if let id = items[row].id, menu == nil, !historyMode { PickHistory.shared.record(query, id: id) }
        apply(items[row].perform(alternate))
    }

    private func apply(_ outcome: ResultItem.Outcome) {
        switch outcome {
        case .hide:
            hide()
        case .refresh:
            update(keepSelection: true)
        case .setQuery(let s):
            setQuery(s)
            focusField()
            update()
        case .ai(let request):
            startAnswer(request)
        case .showAnswer(let entry):
            showStoredAnswer(entry)
        case .script(let script):
            run(script)
        case .document(let doc):
            showDocument(doc)
        }
    }

    // MARK: - Scripts

    private func run(_ script: Script) {
        if script.header.mode == .output { return showOutput(of: script) }
        guard let process = ScriptRunner.launch(script, onExit: { [weak self] in self?.scriptDidExit($0) }) else {
            NSSound.beep()
            return
        }
        running = (process, script)
        setQuery("")
        startWaiting()
        update()
    }

    /// Hides the panel unless a menu arrives soon; the script keeps running either way.
    private func startWaiting() {
        runningTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.menu == nil else { return }
            self.hide()
        }
        runningTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    private func stopWaiting() {
        runningTimeout?.cancel()
        runningTimeout = nil
        running = nil
    }

    private func scriptDidExit(_ process: Process) {
        guard running?.process === process else { return }
        stopWaiting()
        if menu == nil, panel.isVisible { hide() }
    }

    /// `mode: output`: show what the script prints like an answer; ↩ copies it.
    private func showOutput(of script: Script) {
        answerTask?.cancel()
        let request = AIRequest(title: script.title, icon: ScriptProvider.icon(script), system: "", prompt: "",
                                maxTokens: 0, rawCopy: false, question: nil, allowsFollowUp: false)
        answering = request
        answerDone = false
        answerView.start(request, model: script.fileName)
        answerView.setStatus("Running \(script.fileName)…")
        setAnswerVisible(true)
        let start = Date()
        answerTask = Task { @MainActor [weak self] in
            let (text, status) = await ScriptRunner.output(of: script)
            guard let self, !Task.isCancelled, self.answering != nil else { return }
            let body = text.trimmingCharacters(in: .newlines)
            // A fence keeps columns aligned (monospaced) and makes ↩ copy just the output.
            if !body.isEmpty { self.showAnswerText("```text\n" + body + "\n```") }
            if status == 0 {
                self.finishAnswer(.success(()), model: script.fileName, request: request,
                                  start: start, record: false)
            } else {
                self.answerView.fail("\(script.fileName) exited with status \(status)")
                self.resize()
            }
        }
    }

    // MARK: - Menu

    /// Shows a script's options (`Blink --menu`). `reply` gets the chosen line, or nil when dismissed.
    func presentMenu(prompt: String, options: [String], reply: @escaping (String?) -> Void) {
        if isHiding { finishHide() }
        endMenu(nil)
        exitAnswer()
        historyMode = false
        runningTimeout?.cancel()
        menu = (prompt, options, reply)
        if panel.isVisible {
            setQuery("")
            update()
        } else {
            show()
        }
    }

    private func endMenu(_ choice: String?) {
        guard let menu else { return }
        self.menu = nil
        menu.reply(choice)
    }

    /// Picked a line: hide, or keep waiting if the script that asked is still going (it may ask again).
    private func chooseMenu(_ choice: String) -> ResultItem.Outcome {
        endMenu(choice)
        guard let running, running.process.isRunning else { return .hide }
        setQuery("")
        startWaiting()
        return .refresh
    }

    /// Options in their original order; typing filters them like dmenu -i: every word must appear,
    /// exact lines first, then prefix matches, then the rest. Text after a tab is searched but not shown.
    private func menuItems(_ options: [String], matching query: String) -> [ResultItem] {
        let icon = running.map { ScriptProvider.icon($0.script) } ?? Icons.tile("list.bullet", .systemGray)
        let q = query.lowercased()
        let words = q.split(separator: " ")
        let matches = options.enumerated().compactMap { i, option -> (index: Int, score: Double, option: String)? in
            let o = option.lowercased()
            guard words.allSatisfy({ o.contains($0) }) else { return nil }
            let shown = o.prefix { $0 != "\t" }
            return (i, q.isEmpty ? 0 : shown == q ? 2 : shown.hasPrefix(q) ? 1 : 0, option)
        }
        return matches
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { match in
                ResultItem(title: String(match.option.prefix { $0 != "\t" }), subtitle: nil, icon: .image(icon), actionHint: "Select",
                           score: match.score, perform: { [weak self] _ in self?.chooseMenu(match.option) ?? .hide })
            }
    }

    // MARK: - History

    private func historyItems(matching query: String) -> [ResultItem] {
        let icon = Icons.tile("clock.arrow.circlepath", .systemGray)
        let entries = AnswerHistory.shared.entries.compactMap { entry -> ResultItem? in
            let score = query.isEmpty ? 1 : FuzzyMatcher.score(query, entry.question)
            guard let score else { return nil }
            let firstLine = AnswerText.copyText(entry.answer).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return ResultItem(title: entry.question,
                              subtitle: Self.relativeDate.localizedString(for: entry.date, relativeTo: Date()) + " · " + firstLine,
                              icon: .image(icon), actionHint: "Show", score: score,
                              perform: { _ in .showAnswer(entry) })
        }
        return query.isEmpty ? entries : entries.sorted { $0.score > $1.score }
    }

    private static let relativeDate: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    /// Reopens an earlier answer as if it had just finished — copy, follow up and ⇧↩ all work.
    private func showStoredAnswer(_ entry: AnswerHistory.Entry) {
        answerTask?.cancel()
        let request = AIRequest(title: entry.question, icon: AIProvider.askIcon,
                                system: AIProvider.askSystemPrompt(lookup: true), prompt: entry.question,
                                maxTokens: 768, rawCopy: false, question: entry.question)
        answering = request
        answerDone = true
        answerView.start(request, model: entry.model)
        answerView.append(entry.answer)
        let age = Date().timeIntervalSince(entry.date) < 60 ? "just now"
            : Self.relativeDate.localizedString(for: entry.date, relativeTo: Date())
        answerView.finish(model: entry.model, seconds: entry.seconds, request: request,
                          sources: entry.sources, note: "from history, " + age)
        setAnswerVisible(true)
    }

    // MARK: - Answer mode

    private func showDocument(_ doc: Document) {
        answerTask?.cancel()
        let request = AIRequest(title: doc.title, icon: doc.icon, system: "", prompt: "", maxTokens: 0,
                                rawCopy: true, question: nil, allowsFollowUp: false)
        answering = request
        answerDone = false
        document = doc
        answerView.start(request, model: "")
        answerView.setStatus(doc.loading)
        setAnswerVisible(true)
        if let slow = doc.slowLoading {
            let request = answering
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                guard let self, !self.answerDone, self.answering?.title == request?.title else { return }
                self.answerView.setStatus(slow)
            }
        }
        answerTask = Task { @MainActor [weak self] in
            let content = await doc.load()
            guard let self, !Task.isCancelled, self.answering != nil else { return }
            self.answerDone = true
            self.answerView.showDocument(content.body, text: content.copy, status: content.status,
                                         hint: content.copy.isEmpty ? "⎋ Back" : doc.hint)
            self.resize()
        }
    }

    private func startAnswer(_ request: AIRequest) {
        answerTask?.cancel()
        answering = request
        answerDone = false
        let backend = AI.backend
        let start = Date()
        answerView.start(request, model: backend.model)
        setAnswerVisible(true)
        // A "?" reply that might be a `SEARCH:` directive is held back until it clearly isn't one.
        var held: String? = request.question == nil ? nil : ""
        answerTask = backend.chat(
            system: request.system, prompt: request.prompt, image: request.image, maxTokens: request.maxTokens,
            onText: { [weak self] chunk in
                guard let self, self.answering != nil else { return }
                guard let h = held.map({ $0 + chunk }) else { return self.showAnswerText(chunk) }
                if SearchDirective.isPossible(h) { held = h; return }
                held = nil
                self.showAnswerText(h)
            },
            completion: { [weak self] result in
                guard let self, self.answering != nil else { return }
                if case .success = result, let h = held, let question = request.question {
                    if let titles = SearchDirective.titles(h) {
                        return self.lookUp(question, titles: titles, request: request, start: start)
                    }
                    self.showAnswerText(h)
                }
                self.finishAnswer(result, model: backend.model, request: request, start: start)
            })
    }

    private func showAnswerText(_ text: String) {
        answerView.append(text)
        scheduleResize()
    }

    /// - Parameter record: keep "?" answers in the history (not Blink's own "search the web" notes).
    private func finishAnswer(_ result: Result<Void, Error>, model: String, request: AIRequest,
                              start: Date, sources: [String] = [], record: Bool = true) {
        switch result {
        case .success:
            answerDone = true
            let seconds = Date().timeIntervalSince(start)
            answerView.finish(model: model, seconds: seconds, request: request, sources: sources)
            let answer = answerView.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if record, request.question != nil, !answer.isEmpty {
                AnswerHistory.shared.add(.init(question: request.historyTitle, answer: answer, model: model,
                                               seconds: seconds, sources: sources, date: Date()))
            }
        case .failure(let error):
            answerView.fail(error.localizedDescription)
        }
        resize()
    }

    /// The model asked for current information: find the Wikipedia articles it named and let Gemini read them.
    /// Other models (local, Gemma) pick outdated articles and are slow with long pages, so they just get
    /// the ⇧↩ hint — an outdated answer with a source attached is worse than none.
    private func lookUp(_ question: String, titles: [String], request: AIRequest, start: Date) {
        let backend = AI.backend
        let done: (String) -> Void = { [weak self] message in
            guard let self else { return }
            self.showAnswerText(message)
            self.finishAnswer(.success(()), model: backend.model, request: request,
                              start: start, record: false)
        }
        let engine = Settings.searchEngine.name
        guard let gemini = backend as? Gemini, gemini.canReadURLs else {
            return done("This needs current information. Press ⇧↩ to search \(engine).")
        }
        answerView.setStatus(titles.isEmpty ? "Searching Wikipedia…" : "Reading Wikipedia: \(titles.joined(separator: ", "))…")
        answerTask = Task { @MainActor [weak self] in
            let found = await Wikipedia.resolve(titles, fallback: question)
            guard let self, !Task.isCancelled, self.answering != nil else { return }
            guard !found.isEmpty else { return done("I couldn't find this on Wikipedia. Press ⇧↩ to search \(engine).") }
            let urls = found.map { Wikipedia.url(for: $0).absoluteString }.joined(separator: "\n")
            // request.prompt, not just the question: a follow-up carries the earlier exchange.
            self.answerTask = gemini.chat(
                system: AIProvider.groundedSystemPrompt(), prompt: request.prompt + "\n\n" + urls,
                maxTokens: request.maxTokens, readURLs: true,
                onText: { [weak self] chunk in
                    guard let self, self.answering != nil else { return }
                    self.showAnswerText(chunk)
                },
                completion: { [weak self] result in
                    guard let self, self.answering != nil else { return }
                    self.finishAnswer(result, model: backend.model, request: request, start: start, sources: found)
                })
        }
    }

    /// ⇧↩ on a "?" answer: search the web for the question.
    private func searchWeb() -> Bool {
        guard let question = answering?.question else { return false }
        WebSearch.open(question)
        hide()
        return true
    }

    // MARK: - Follow-up

    private func enterFollowUp() {
        guard let request = answering, request.allowsFollowUp, answerDone, !answerView.text.isEmpty else {
            NSSound.beep()
            return
        }
        followUp = (request, answerView.text, query)
        setQuery("")
        setMode(.followUp)
        answerView.setHint("↩ Send · ⎋ Cancel")
        focusField()
    }

    private func leaveFollowUp() {
        guard let followUp else { return }
        self.followUp = nil
        setQuery(followUp.query)
        setMode(.search)
        answerView.setHint(AnswerView.hints(for: followUp.base, text: answerView.text))
        focusField()
    }

    private func sendFollowUp() {
        guard let followUp else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { NSSound.beep(); return }
        self.followUp = nil
        setMode(.search)
        startAnswer(AIProvider.followUp(to: followUp.base, answer: followUp.answer, text: text))
    }

    /// Leaves answer mode (cancelling any running request) and shows the results again.
    private func exitAnswer() {
        guard answering != nil else { return }
        if followUp != nil { followUp = nil; setMode(.search) }
        answerTask?.cancel()
        answerTask = nil
        answering = nil
        document = nil
        setAnswerVisible(false)
        if panel.firstResponder !== field.currentEditor() { focusField() }
    }

    // MARK: - Prefix chip

    private var query: String { (chip?.prefix ?? "") + field.stringValue }

    /// Sets the whole query; a leading "? ", "> " or "kill " becomes the chip.
    private func setQuery(_ s: String) {
        if let (prefix, trigger, rest) = QueryPrefix.match(s) {
            setChip(prefix, trigger: trigger)
            field.stringValue = rest
        } else {
            setChip(nil)
            field.stringValue = s
        }
    }

    /// Typing the space after a prefix turns it into the chip, keeping the caret where it was in the text.
    private func absorbPrefix() {
        guard chip == nil, menu == nil, !historyMode, let (prefix, trigger, rest) = QueryPrefix.match(field.stringValue)
        else { return }
        let caret = field.currentEditor()?.selectedRange.location ?? 0
        setChip(prefix, trigger: trigger)
        field.stringValue = rest
        let location = min(max(caret - trigger.utf16.count - 1, 0), (rest as NSString).length)
        field.currentEditor()?.selectedRange = NSRange(location: location, length: 0)
    }

    /// ⌫ at the start of the text: drop the chip. With nothing typed yet the prefix comes back as text,
    /// so ⌫ right after the space undoes it.
    private func removeChip() {
        guard chip != nil else { return }
        let rest = field.stringValue
        let trigger = chipTrigger
        setChip(nil)
        field.stringValue = rest.isEmpty ? trigger : rest
        let location = rest.isEmpty ? (trigger as NSString).length : 0
        field.currentEditor()?.selectedRange = NSRange(location: location, length: 0)
    }

    private func setChip(_ prefix: QueryPrefix?, trigger: String = "") {
        chipTrigger = trigger
        guard prefix != chip else { return }
        chip = prefix
        if let prefix { chipView.configure(prefix) }
        chipView.isHidden = prefix == nil
        fieldAfterIcon.isActive = prefix == nil
        fieldAfterChip.isActive = prefix != nil
        if prefix != nil, panel.isVisible { chipView.animateIn() }
    }

    /// The field editor draws the placeholder and text; blended into the glass like the icon.
    private func blendFieldEditor() {
        field.currentEditor()?.layer?.compositingFilter = "plusL"
    }

    /// Focus the search field with the caret at the end (makeFirstResponder alone selects all,
    /// and the next keystroke would replace the whole query).
    private func focusField() {
        panel.makeFirstResponder(field)
        blendFieldEditor()
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    /// ↩: paste over the selection the text came from, or copy. ⇧↩ (`copyOnly`) always copies.
    private func useAnswer(copyOnly: Bool) {
        guard let request = answering, answerDone, !answerView.text.isEmpty else { NSSound.beep(); return }
        let raw = answerView.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = request.rawCopy ? raw : AnswerText.copyText(raw)
        if let selection = request.replaces, !copyOnly {
            hide { selection.replace(with: text) }
        } else {
            Pasteboard.copy(text)
            hide()
        }
    }

    private func setAnswerVisible(_ visible: Bool) {
        answerView.isHidden = !visible
        scroll.isHidden = visible || items.isEmpty
        resize()
    }

    /// Streaming tokens arrive in bursts; resize at most once per run-loop turn (after the text renders).
    private func scheduleResize() {
        guard !resizePending else { return }
        resizePending = true
        DispatchQueue.main.async { [weak self] in
            self?.resizePending = false
            self?.resize()
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        let row = min(max(table.selectedRow + delta, 0), items.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    private func accessoryText(for row: Int) -> String {
        if row == table.selectedRow {
            let hint = items[row].actionHint
            return hint.isEmpty ? "" : "↩ " + hint
        }
        return row < 9 ? "⌘\(row + 1)" : ""
    }

    private func refreshAccessories() {
        table.enumerateAvailableRowViews { rowView, row in
            (rowView.view(atColumn: 0) as? ResultCell)?.setAccessory(self.accessoryText(for: row), selected: row == self.table.selectedRow)
        }
    }

    @objc private func rowClicked() {
        activate(row: table.clickedRow, alternate: Self.shiftHeld)
    }

    /// Debug: lay out the panel for `query` and render it to PNG (used by --selftest).
    func snapshotPNG(query: String) -> Data? {
        anchor = NSPoint(x: 0, y: 800)
        exitAnswer()
        setQuery(query)
        update()
        return snapshotCurrentPNG()
    }

    /// Debug: an answer as reopened from the history — used by --selftest.
    func snapshotAnswerPNG(_ answer: String) -> Data? {
        anchor = NSPoint(x: 0, y: 1400)
        showStoredAnswer(AnswerHistory.Entry(question: "How do I list files?", answer: answer, model: "selftest",
                                             seconds: 1, sources: [], date: Date()))
        return snapshotCurrentPNG()
    }

    func snapshotOutputPNG(_ output: String) -> Data? {
        anchor = NSPoint(x: 0, y: 1400)
        let request = AIRequest(title: "Work period", icon: AIProvider.askIcon, system: "", prompt: "",
                                maxTokens: 0, rawCopy: false, question: nil, allowsFollowUp: false)
        answering = request
        answerDone = true
        answerView.start(request, model: "work-period")
        answerView.append("```text\n" + output + "\n```")
        answerView.finish(model: "work-period", seconds: 0.1, request: request)
        setAnswerVisible(true)
        return snapshotCurrentPNG()
    }

    /// Debug: a Document once it has loaded — used by --selftest.
    func snapshotDocumentPNG(_ doc: Document) -> Data? {
        anchor = NSPoint(x: 0, y: 1400)
        showDocument(doc)
        let deadline = Date().addingTimeInterval(10)
        while !answerDone, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return snapshotCurrentPNG()
    }

    /// Debug: run the first result (e.g. an AI request) — used by --selftest.
    func debugActivateFirst() { activate(row: 0, alternate: false) }
    var debugAnswerFinished: Bool { answering == nil || answerDone || answerTask == nil || answerView.isFailed }
    var debugAnswerText: String { answerView.text }
    var debugAnswerStatus: String { answerView.statusText }
    var debugAnswerDisplayed: String { answerView.displayedText }
    func debugSetQuery(_ q: String) { setQuery(q); controlTextDidChange(Notification(name: .init(""))) }
    func debugMoveSelection(_ delta: Int) { moveSelection(delta) }
    func debugRows(for query: String) -> [String] {
        exitAnswer()
        setQuery(query)
        update()
        return items.map { $0.title + ($0.subtitle.map { " [\($0)]" } ?? "") }
    }
    func debugHistoryRows() -> [String] {
        exitAnswer()
        setQuery("")
        historyMode = true
        update()
        defer { historyMode = false }
        return items.map { $0.title + ($0.subtitle.map { " [\($0)]" } ?? "") }
    }
    /// Tab, type `text`, ↩.
    func debugFollowUp(_ text: String) {
        enterFollowUp()
        field.stringValue = text
        sendFollowUp()
    }

    func snapshotCurrentPNG() -> Data? {
        let view = shell.card
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: - Layout

    private func resize() {
        if answering != nil {
            // Grow down to near the bottom of the screen before the answer starts scrolling.
            let bottom = (panel.screen ?? NSScreen.main)?.visibleFrame.minY ?? 0
            let room = anchor.y - bottom - 24 - Self.searchHeight - 1
            let height = Self.searchHeight + answerView.preferredHeight(panelWidth: Self.width, maxHeight: room)
            divider.isHidden = false
            setCardFrame(height: height)
            return
        }
        let rows = min(items.count, Self.maxVisibleRows)
        let listHeight = rows == 0 ? 0 : Self.listPadding * 2 + CGFloat(rows) * Self.rowHeight
        let height = Self.searchHeight + listHeight
        divider.isHidden = rows == 0
        scroll.isHidden = rows == 0
        setCardFrame(height: height)
    }

    /// The window extends past the card by the shell margin on every side.
    private func setCardFrame(height: CGFloat) {
        let card = NSRect(x: anchor.x, y: anchor.y - height, width: Self.width, height: height)
        panel.setFrame(card.insetBy(dx: -CardShell.margin, dy: -CardShell.margin), display: true)
    }

    private enum Mode { case search, kill, history, followUp, menu, running, ask, instruct, files, port, define }

    private func setMode(_ mode: Mode) {
        let (symbol, tint, placeholder): (String, NSColor, String) = switch mode {
        case .search: ("magnifyingglass", .secondaryLabelColor, "Search…")
        case .kill: ("xmark.octagon", .systemRed, "Process name or PID…")
        case .history: ("clock.arrow.circlepath", .secondaryLabelColor,
                        AnswerHistory.shared.entries.isEmpty ? "No answers yet — ask with ?" : "Search earlier answers…")
        case .followUp: ("bubble.left", .secondaryLabelColor, "Ask a follow-up…")
        case .menu: ("list.bullet", .secondaryLabelColor, menu.map { $0.prompt.isEmpty ? "Choose…" : $0.prompt } ?? "Choose…")
        case .ask: ("sparkles", AIProvider.tint.readable, "Ask anything…")
        case .files: ("folder", NSColor.systemBlue.readable, "Folders and files…")
        case .port: ("network", NSColor.systemTeal.readable, "Port number or process…")
        case .define: ("character.book.closed", NSColor.systemBrown.readable, "Word to define…")
        case .instruct: ("wand.and.stars", AIProvider.tint.readable, "What should happen to the text?")
        case .running: ("hourglass", .secondaryLabelColor, "Running \(running?.script.title ?? "script")…")
        }
        field.placeholder = placeholder
        guard modeSymbol != symbol else { return }
        modeSymbol = symbol
        modeIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 24, weight: .regular))
        modeIcon.contentTintColor = tint
    }

    private func buildUI() {
        let container = NSView()

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Self.fieldFont
        field.cell?.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        setMode(.search)

        let column = NSTableColumn(identifier: .init("main"))
        column.resizingMask = .autoresizingMask
        column.width = Self.width
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Self.rowHeight
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)

        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.contentView.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: Self.listPadding, left: 0, bottom: Self.listPadding, right: 0)

        answerView.isHidden = true
        answerView.forwardKey = { [weak self] event in
            guard let self else { return }
            self.focusField()
            self.field.currentEditor()?.keyDown(with: event)
        }

        chipView.isHidden = true
        for v in [modeIcon, chipView, field, divider, scroll, answerView] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        // Spotlight blends its icon and text into the glass (plus-lighter), so they take on its brightness and tint.
        for v in [modeIcon, field] as [NSView] {
            v.wantsLayer = true
            v.layer?.compositingFilter = "plusL"
        }
        NSLayoutConstraint.activate([
            modeIcon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            modeIcon.centerYAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight / 2 - 1),
            modeIcon.widthAnchor.constraint(equalToConstant: 28),
            chipView.leadingAnchor.constraint(equalTo: modeIcon.trailingAnchor, constant: 12),
            chipView.centerYAnchor.constraint(equalTo: modeIcon.centerYAnchor),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            field.centerYAnchor.constraint(equalTo: modeIcon.centerYAnchor),
            // Spotlight's line: 600 pt wide in the bar's last point.
            divider.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight - 1),
            divider.heightAnchor.constraint(equalToConstant: 1),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            answerView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            answerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            answerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        fieldAfterIcon = field.leadingAnchor.constraint(equalTo: modeIcon.trailingAnchor, constant: 14) // caret at Spotlight's x 62.5
        fieldAfterChip = field.leadingAnchor.constraint(equalTo: chipView.trailingAnchor, constant: 8)
        fieldAfterIcon.isActive = true
        let answerBottom = answerView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        answerBottom.priority = .dragThatCannotResizeWindow
        answerBottom.isActive = true
        // Low priority so the (hidden) list can't force the window taller than the search bar.
        let bottom = scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        bottom.priority = .dragThatCannotResizeWindow
        bottom.isActive = true

        shell = Self.makeShell(containing: container)
        panel.contentView = shell
        panel.hasShadow = !shell.drawsShadow
        panel.delegate = self
        panel.keyEquivalentHandler = { [weak self] in self?.handleKeyEquivalent($0) ?? false }
        panel.cancelHandler = { [weak self] in
            guard let self else { return }
            if self.followUp != nil { self.leaveFollowUp() } else if self.answering != nil { self.exitAnswer() } else { self.hide() }
        }
    }

    /// Liquid Glass on macOS 26+ (see GlassCard), vibrant blur with rounded mask before that.
    private static func makeShell(containing content: NSView) -> CardShell {
        if #available(macOS 26.0, *) {
            return CardShell(card: GlassCard(content: content, cornerRadius: cornerRadius), content: content,
                             radius: cornerRadius, drawsShadow: false)
        }
        let radius: CGFloat = 16
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = roundedMask(radius: radius)
        let border = HairlineBorder(radius: radius)
        for v in [content, border] {
            v.translatesAutoresizingMaskIntoConstraints = false
            effect.addSubview(v)
            NSLayoutConstraint.activate([
                v.topAnchor.constraint(equalTo: effect.topAnchor),
                v.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
                v.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
                v.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            ])
        }
        return CardShell(card: effect, content: content, radius: radius)
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let img = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        img.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        img.resizingMode = .stretch
        return img
    }

    // MARK: - Keyboard

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.contains(.command), let key = event.charactersIgnoringModifiers else { return false }
        if let n = Int(key), (1...9).contains(n) {
            if answering == nil {
                activate(row: n - 1, alternate: flags.contains(.shift))
            } else if let url = answerView.sourceURL(n - 1) {
                NSWorkspace.shared.open(url)
                hide()
            }
            return true
        }
        switch key {
        case ",": hide(); onOpenSettings(); return true
        case "w", "q": hide(); return true
        default: return false
        }
    }
}

// MARK: - NSTextFieldDelegate

extension LauncherController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) {
        if followUp != nil { return } // typing a follow-up keeps the answer on screen
        absorbPrefix()
        if menu == nil, running != nil { stopWaiting() } // typing while a script starts means a new search
        exitAnswer() // editing the query abandons the current answer
        update()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if answering != nil { return handleAnswerCommand(sel) }
        switch sel {
        case #selector(NSResponder.moveDown(_:)):
            moveSelection(1)
        case #selector(NSResponder.moveUp(_:)):
            if query.isEmpty, !historyMode, menu == nil {
                historyMode = true
                update()
            } else {
                moveSelection(-1)
            }
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            moveSelection(Self.maxVisibleRows)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            moveSelection(-Self.maxVisibleRows)
        case #selector(NSResponder.insertNewline(_:)):
            // Like dmenu: with nothing matching, ↩ returns the typed text.
            if menu != nil, items.isEmpty {
                let text = field.stringValue.trimmingCharacters(in: .whitespaces)
                if !text.isEmpty { apply(chooseMenu(text)) }
            } else {
                // ⇧↩ arrives as a plain newline; the alternate action (reveal, force quit) checks the key state.
                activate(row: table.selectedRow, alternate: Self.shiftHeld)
            }
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): // ⌥↩: plain ↩, not a newline in the field
            activate(row: table.selectedRow, alternate: false)
        case #selector(NSResponder.deleteBackward(_:)):
            guard chip != nil, field.currentEditor()?.selectedRange == NSRange(location: 0, length: 0) else { return false }
            removeChip()
            update()
        case #selector(NSResponder.cancelOperation(_:)):
            if !query.isEmpty {
                setQuery("")
                update()
            } else if historyMode {
                historyMode = false
                update()
            } else {
                hide()
            }
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }

    private func handleAnswerCommand(_ sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)):
            if followUp != nil {
                sendFollowUp()
            } else if Self.shiftHeld, let alternate = document?.alternate {
                alternate()
                hide()
            } else if Self.shiftHeld && searchWeb() {
            } else {
                useAnswer(copyOnly: Self.shiftHeld)
            }
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): // ⌥↩: plain ↩
            if followUp != nil { sendFollowUp() } else { useAnswer(copyOnly: false) }
        case #selector(NSResponder.cancelOperation(_:)):
            if followUp != nil { leaveFollowUp() } else { exitAnswer() }
        case #selector(NSResponder.moveDown(_:)):
            answerView.scroll(by: 1)
        case #selector(NSResponder.moveUp(_:)):
            answerView.scroll(by: -1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            answerView.scroll(by: 8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            answerView.scroll(by: -8)
        case #selector(NSResponder.insertTab(_:)):
            if followUp == nil { enterFollowUp() }
        case #selector(NSResponder.insertBacktab(_:)):
            break
        default:
            return false
        }
        return true
    }
}

// MARK: - Table

extension LauncherController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = tableView.makeView(withIdentifier: ResultCell.id, owner: nil) as? ResultCell ?? ResultCell(frame: .zero)
        cell.configure(items[row])
        cell.setAccessory(accessoryText(for: row), selected: row == table.selectedRow)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        // Reuse: a fresh row view per call piles up (each keeps its own layer backing store).
        tableView.makeView(withIdentifier: ResultRowView.id, owner: nil) as? ResultRowView ?? ResultRowView()
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshAccessories()
    }
}

// MARK: - Window

extension LauncherController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}

/// Search field with a caret in the text color (white in dark mode) instead of the accent color, and its
/// placeholder as a label on top: Spotlight's is added onto the glass, which the field editor's text isn't.
private final class SearchField: NSTextField {
    private let placeholderLabel = BlendedLabel()

    var placeholder: String {
        get { placeholderLabel.stringValue }
        set { placeholderLabel.stringValue = newValue }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        placeholderLabel.textColor = .secondaryLabelColor // = placeholderTextColor, which a label draws a shade darker
        placeholderLabel.lineBreakMode = .byTruncatingTail
        addSubview(placeholderLabel)
    }

    required init?(coder: NSCoder) { fatalError() }

    override class var cellClass: AnyClass? {
        get { CaretCell.self }
        set {}
    }

    override var font: NSFont? {
        didSet { placeholderLabel.font = font }
    }

    override var stringValue: String {
        didSet { placeholderLabel.isHidden = !stringValue.isEmpty }
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        placeholderLabel.isHidden = !stringValue.isEmpty
    }

    override func layout() {
        super.layout()
        placeholderLabel.frame = cell?.titleRect(forBounds: bounds) ?? bounds
    }

    private final class CaretCell: NSTextFieldCell {
        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let editor = super.setUpFieldEditorAttributes(textObj)
            (editor as? NSTextView)?.insertionPointColor = .labelColor
            return editor
        }
    }
}

/// Subtle 1px edge so the panel separates from busy backgrounds (pre-macOS 26 look).
private final class HairlineBorder: NSView {
    let radius: CGFloat
    init(radius: CGFloat) { self.radius = radius; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        (dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.10)).setStroke()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        path.lineWidth = 1
        path.stroke()
    }
}
