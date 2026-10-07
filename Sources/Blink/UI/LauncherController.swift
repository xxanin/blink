import AppKit
import BlinkCore

/// Owns the panel, routes queries to providers and handles all keyboard interaction.
final class LauncherController: NSObject {
    let panel = LauncherPanel()

    private let field = SearchField()
    private let modeIcon = NSImageView()
    private let divider = NSBox()
    private let scroll = NSScrollView()
    private let table = NSTableView()
    private var items: [ResultItem] = []
    private let answerView = AnswerView()
    private var shell: CardShell!
    private var isHiding = false

    // Answer mode: a model reply is shown instead of the result list.
    private var answering: AIRequest?
    private var answerTask: Task<Void, Never>?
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
    private let calculator = CalculatorProvider()
    private let currency = CurrencyProvider()
    private let units = UnitProvider()
    private let timeZones = TimeZoneProvider()
    private let system = SystemProvider()
    let commands = CommandProvider()
    let ai = AIProvider()
    private let scripts = ScriptProvider()
    private var providers: [Provider] {
        [ai, calculator, currency, units, timeZones, apps, scripts, system, commands, processes]
    }

    private static let width: CGFloat = 680
    private static let searchHeight: CGFloat = 58
    private static let rowHeight: CGFloat = 58
    private static let fieldFont = NSFont.systemFont(ofSize: 26, weight: .regular)
    private static let maxVisibleRows = 8
    private static let listPadding: CGFloat = 6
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
        field.stringValue = ""
        update()
        shell.animateIn()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func hide(then completion: (() -> Void)? = nil) {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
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
        field.stringValue = ""
        answerView.clear()
        update()
    }

    // MARK: - Querying

    private func update(keepSelection: Bool = false) {
        let previous = table.selectedRow
        let query = field.stringValue
        let killQuery = Self.killQuery(query)

        if let menu {
            items = menuItems(menu.options, matching: query.trimmingCharacters(in: .whitespaces))
        } else if running != nil {
            items = []
        } else if historyMode {
            items = historyItems(matching: query.trimmingCharacters(in: .whitespaces))
        } else if let killQuery {
            items = processes.results(for: killQuery)
        } else {
            let q = query.trimmingCharacters(in: .whitespaces)
            let sources: [Provider] = [ai, calculator, currency, units, timeZones, apps, scripts, system, commands]
            items = sources
                .flatMap { $0.results(for: q) }
                .sorted { $0.score > $1.score }
            if items.count > 40 { items.removeLast(items.count - 40) }
            // Nothing matched: offer to ask the AI or search the web instead.
            if items.isEmpty, q.count >= 2 {
                items = [ai.fallbackItem(for: q), WebSearch.item(q)].compactMap { $0 }
            }
            // "?…" or an exact transform keyword: start loading the model while the user types.
            if AIProvider.wantsModel(q) { AI.backend.warmUp() }
        }
        setMode(menu != nil ? .menu : running != nil ? .running
                : historyMode ? .history : killQuery != nil ? .kill : .search)

        table.reloadData()
        if !items.isEmpty {
            let row = keepSelection ? min(max(previous, 0), items.count - 1) : 0
            table.selectRowIndexes([row], byExtendingSelection: false)
            table.scrollRowToVisible(row)
        }
        resize()
    }

    /// "kill chrome" → "chrome"; "kill " → "" (list everything).
    private static func killQuery(_ q: String) -> String? {
        guard q.lowercased().hasPrefix("kill ") else { return nil }
        return String(q.dropFirst(5)).trimmingCharacters(in: .whitespaces)
    }

    private func activate(row: Int, alternate: Bool) {
        guard items.indices.contains(row) else { return }
        apply(items[row].perform(alternate))
    }

    private func apply(_ outcome: ResultItem.Outcome) {
        switch outcome {
        case .hide:
            hide()
        case .refresh:
            update(keepSelection: true)
        case .setQuery(let s):
            field.stringValue = s
            field.currentEditor()?.selectedRange = NSRange(location: (s as NSString).length, length: 0)
            update()
        case .ai(let request):
            startAnswer(request)
        case .showAnswer(let entry):
            showStoredAnswer(entry)
        case .script(let script):
            run(script)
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
        field.stringValue = ""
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
                self.finishAnswer(.success(AIStats(seconds: 0, tokens: 0)), model: script.fileName, request: request,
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
            field.stringValue = ""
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
        field.stringValue = ""
        startWaiting()
        return .refresh
    }

    /// Options in their original order; typing ranks them by match like dmenu's fuzzy patches.
    private func menuItems(_ options: [String], matching query: String) -> [ResultItem] {
        let icon = running.map { ScriptProvider.icon($0.script) } ?? Icons.tile("list.bullet", .systemGray)
        let matches = options.enumerated().compactMap { i, option -> (index: Int, score: Double, option: String)? in
            if query.isEmpty { return (i, 0, option) }
            return FuzzyMatcher.score(query, option).map { (i, $0, option) }
        }
        return matches
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { match in
                ResultItem(title: match.option, subtitle: nil, icon: .image(icon), actionHint: "Select",
                           score: match.score, perform: { [weak self] _ in self?.chooseMenu(match.option) ?? .hide })
            }
    }

    // MARK: - History

    private func historyItems(matching query: String) -> [ResultItem] {
        let icon = Icons.tile("clock.arrow.circlepath", .systemGray)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return AnswerHistory.shared.entries.compactMap { entry in
            let score = query.isEmpty ? 1 : FuzzyMatcher.score(query, entry.question)
            guard let score else { return nil }
            let firstLine = AnswerText.copyText(entry.answer).split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return ResultItem(title: entry.question,
                              subtitle: formatter.localizedString(for: entry.date, relativeTo: Date()) + " · " + firstLine,
                              icon: .image(icon), actionHint: "Show", score: score,
                              perform: { _ in .showAnswer(entry) })
        }.sorted { query.isEmpty ? false : $0.score > $1.score }
    }

    /// Reopens an earlier answer as if it had just finished — copy, follow up and ⌘↩ all work.
    private func showStoredAnswer(_ entry: AnswerHistory.Entry) {
        answerTask?.cancel()
        let request = AIRequest(title: entry.question, icon: AIProvider.askIcon,
                                system: AIProvider.askSystemPrompt(lookup: true), prompt: entry.question,
                                maxTokens: 768, rawCopy: false, question: entry.question)
        answering = request
        answerDone = true
        answerView.start(request, model: entry.model)
        answerView.append(entry.answer)
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        answerView.finish(model: entry.model, stats: AIStats(seconds: entry.seconds, tokens: 0), request: request,
                          sources: entry.sources, note: "from history, " + formatter.localizedString(for: entry.date, relativeTo: Date()))
        setAnswerVisible(true)
    }

    // MARK: - Answer mode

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
    private func finishAnswer(_ result: Result<AIStats, Error>, model: String, request: AIRequest,
                              start: Date, sources: [String] = [], record: Bool = true) {
        switch result {
        case .success(let stats):
            answerDone = true
            let total = AIStats(seconds: Date().timeIntervalSince(start), tokens: stats.tokens)
            answerView.finish(model: model, stats: total, request: request, sources: sources)
            let answer = answerView.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if record, request.question != nil, !answer.isEmpty {
                AnswerHistory.shared.add(.init(question: request.historyTitle, answer: answer, model: model,
                                               seconds: total.seconds, sources: sources, date: Date()))
            }
        case .failure(let error):
            answerView.fail(error.localizedDescription)
        }
        resize()
    }

    /// The model asked for current information: find the Wikipedia articles it named and let Gemini read them.
    /// Other models (local, Gemma) pick outdated articles and are slow with long pages, so they just get
    /// the ⌘↩ hint — an outdated answer with a source attached is worse than none.
    private func lookUp(_ question: String, titles: [String], request: AIRequest, start: Date) {
        let backend = AI.backend
        let done: (String) -> Void = { [weak self] message in
            guard let self else { return }
            self.showAnswerText(message)
            self.finishAnswer(.success(AIStats(seconds: 0, tokens: 0)), model: backend.model, request: request,
                              start: start, record: false)
        }
        let engine = Settings.searchEngine.name
        guard let gemini = backend as? Gemini, gemini.canReadURLs else {
            return done("This needs current information. Press ⌘↩ to search \(engine).")
        }
        answerView.setStatus(titles.isEmpty ? "Searching Wikipedia…" : "Reading Wikipedia: \(titles.joined(separator: ", "))…")
        answerTask = Task { @MainActor [weak self] in
            let found = await Wikipedia.resolve(titles, fallback: question)
            guard let self, !Task.isCancelled, self.answering != nil else { return }
            guard !found.isEmpty else { return done("I couldn't find this on Wikipedia. Press ⌘↩ to search \(engine).") }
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

    /// ⌘↩ on a "?" answer: search the web for the question.
    private func searchWeb() -> Bool {
        guard let question = answering?.question else { return false }
        WebSearch.open(question)
        hide()
        return true
    }

    // MARK: - Follow-up

    private func enterFollowUp() {
        guard let request = answering, answerDone, !answerView.text.isEmpty else { NSSound.beep(); return }
        followUp = (request, answerView.text, field.stringValue)
        field.stringValue = ""
        setMode(.followUp)
        answerView.setHint("↩ Send · esc Cancel")
        focusField()
    }

    private func leaveFollowUp() {
        guard let followUp else { return }
        self.followUp = nil
        field.stringValue = followUp.query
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
        setAnswerVisible(false)
        if panel.firstResponder !== field.currentEditor() { focusField() }
    }

    /// Focus the search field with the caret at the end (makeFirstResponder alone selects all,
    /// and the next keystroke would replace the whole query).
    private func focusField() {
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
    }

    /// ↩: paste over the selection the text came from, or copy. ⌥↩ (`copyOnly`) always copies.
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
        if row == table.selectedRow { return items[row].actionHint }
        return row < 9 ? "⌘\(row + 1)" : ""
    }

    private func refreshAccessories() {
        table.enumerateAvailableRowViews { rowView, row in
            (rowView.view(atColumn: 0) as? ResultCell)?.setAccessory(self.accessoryText(for: row))
        }
    }

    @objc private func rowClicked() {
        let alt = NSEvent.modifierFlags.contains(.option)
        activate(row: table.clickedRow, alternate: alt)
    }

    /// Debug: lay out the panel for `query` and render it to PNG (used by --selftest).
    func snapshotPNG(query: String) -> Data? {
        anchor = NSPoint(x: 0, y: 800)
        exitAnswer()
        field.stringValue = query
        update()
        return snapshotCurrentPNG()
    }

    /// Debug: run the first result (e.g. an AI request) — used by --selftest.
    func debugActivateFirst() { activate(row: 0, alternate: false) }
    var debugAnswerFinished: Bool { answering == nil || answerDone || answerTask == nil || answerView.isFailed }
    var debugAnswerText: String { answerView.text }
    var debugAnswerStatus: String { answerView.statusText }
    var debugAnswerDisplayed: String { answerView.displayedText }
    func debugSetQuery(_ q: String) { field.stringValue = q; controlTextDidChange(Notification(name: .init(""))) }
    func debugMoveSelection(_ delta: Int) { moveSelection(delta) }
    func debugRows(for query: String) -> [String] {
        exitAnswer()
        field.stringValue = query
        update()
        return items.map { $0.title + ($0.subtitle.map { " [\($0)]" } ?? "") }
    }
    func debugHistoryRows() -> [String] {
        exitAnswer()
        field.stringValue = ""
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
            let height = Self.searchHeight + 1 + answerView.preferredHeight(panelWidth: Self.width, maxHeight: room)
            divider.isHidden = false
            setCardFrame(height: height)
            return
        }
        let rows = min(items.count, Self.maxVisibleRows)
        let listHeight = rows == 0 ? 0 : 1 + Self.listPadding * 2 + CGFloat(rows) * Self.rowHeight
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

    private enum Mode { case search, kill, history, followUp, menu, running }

    private func setMode(_ mode: Mode) {
        let (symbol, tint, placeholder): (String, NSColor, String) = switch mode {
        case .search: ("magnifyingglass", .secondaryLabelColor, "Search…")
        case .kill: ("xmark.octagon", .systemRed, "Process name or PID…")
        case .history: ("clock.arrow.circlepath", .secondaryLabelColor,
                        AnswerHistory.shared.entries.isEmpty ? "No answers yet — ask with ?" : "Search earlier answers…")
        case .followUp: ("bubble.left", .secondaryLabelColor, "Ask a follow-up…")
        case .menu: ("list.bullet", .secondaryLabelColor, menu.map { $0.prompt.isEmpty ? "Choose…" : $0.prompt } ?? "Choose…")
        case .running: ("hourglass", .secondaryLabelColor, "Running \(running?.script.title ?? "script")…")
        }
        field.placeholderAttributedString = NSAttributedString(string: placeholder, attributes: [
            .font: Self.fieldFont, .foregroundColor: NSColor.secondaryLabelColor,
        ])
        guard modeIcon.toolTip != symbol else { return }
        modeIcon.toolTip = symbol
        modeIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 21, weight: .medium))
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

        divider.boxType = .separator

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

        for v in [modeIcon, field, divider, scroll, answerView] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(v)
        }
        NSLayoutConstraint.activate([
            modeIcon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            modeIcon.centerYAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight / 2),
            modeIcon.widthAnchor.constraint(equalToConstant: 26),
            field.leadingAnchor.constraint(equalTo: modeIcon.trailingAnchor, constant: 12),
            field.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            field.centerYAnchor.constraint(equalTo: modeIcon.centerYAnchor),
            divider.topAnchor.constraint(equalTo: container.topAnchor, constant: Self.searchHeight),
            divider.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            answerView.topAnchor.constraint(equalTo: divider.bottomAnchor),
            answerView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            answerView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        let answerBottom = answerView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        answerBottom.priority = .dragThatCannotResizeWindow
        answerBottom.isActive = true
        // Low priority so the (hidden) list can't force the window taller than the search bar.
        let bottom = scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        bottom.priority = .dragThatCannotResizeWindow
        bottom.isActive = true

        shell = Self.makeShell(containing: container)
        panel.contentView = shell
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
            return CardShell(card: GlassCard(content: content, cornerRadius: 24), content: content, radius: 24)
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
                activate(row: n - 1, alternate: flags.contains(.option))
            } else if let url = answerView.sourceURL(n - 1) {
                NSWorkspace.shared.open(url)
                hide()
            }
            return true
        }
        switch key {
        case "\r": return answering != nil && searchWeb()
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
            if field.stringValue.isEmpty, !historyMode, menu == nil {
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
                activate(row: table.selectedRow, alternate: false)
            }
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): // ⌥↩
            activate(row: table.selectedRow, alternate: true)
        case #selector(NSResponder.cancelOperation(_:)):
            if !field.stringValue.isEmpty {
                field.stringValue = ""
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
            if followUp != nil { sendFollowUp() } else { useAnswer(copyOnly: false) }
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): // ⌥↩
            if followUp != nil { sendFollowUp() } else { useAnswer(copyOnly: true) }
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
        cell.setAccessory(accessoryText(for: row))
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

/// Search field with a caret in the text color (white in dark mode) instead of the accent color.
private final class SearchField: NSTextField {
    override class var cellClass: AnyClass? {
        get { CaretCell.self }
        set {}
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
