import AppKit
import BlinkCore

final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    /// Called with the new combo; returns false if it couldn't be registered.
    var onHotkeyChange: (KeyCombo) -> Bool = { _ in true }
    var onRecordingChange: (Bool) -> Void = { _ in }

    private let recorder = HotkeyRecorder()
    private let currencyPopup = NSPopUpButton()
    private let backendPopup = NSPopUpButton()
    private let modelPopup = NSPopUpButton()
    private let keyField = NSSecureTextField()
    private let inputPopup = NSPopUpButton()
    private let searchPopup = NSPopUpButton()
    private let searchField = NSTextField()
    private let selectionCheckbox = NSButton(checkboxWithTitle: "Transforms use the selected text", target: nil, action: nil)
    private let accessButton = NSButton(title: "Grant Accessibility Access…", target: nil, action: nil)
    private let clearHistoryButton = NSButton(title: "Clear Answer History", target: nil, action: nil)
    private let loginCheckbox = NSButton(checkboxWithTitle: "Launch Blink at login", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")

    init() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Blink Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    func present(message: String? = nil) {
        recorder.combo = Settings.hotkey
        reloadCurrencies()
        reloadInputSources()
        backendPopup.selectItem(at: Settings.aiBackend == .google ? 1 : 0)
        keyField.stringValue = Settings.googleAPIKey
        reloadModels()
        reloadSearchEngine()
        selectionCheckbox.state = Settings.useSelection ? .on : .off
        accessButton.isHidden = Selection.isTrusted || !Settings.useSelection
        loginCheckbox.state = LoginItem.isEnabled ? .on : .off
        setStatus(message, isError: message != nil)
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        recorder.combo = Settings.hotkey
        recorder.onRecordingChange = { [weak self] in self?.onRecordingChange($0) }
        recorder.onCapture = { [weak self] combo in
            guard let self else { return }
            let previous = Settings.hotkey
            Settings.hotkey = combo
            if self.onHotkeyChange(combo) {
                self.setStatus(nil, isError: false)
            } else {
                Settings.hotkey = previous
                self.recorder.combo = previous
                _ = self.onHotkeyChange(previous)
                self.setStatus("\(combo.displayString) is used by another app. Try a different shortcut.", isError: true)
            }
        }

        currencyPopup.target = self
        currencyPopup.action = #selector(currencyChanged)
        inputPopup.target = self
        inputPopup.action = #selector(inputSourceChanged)
        backendPopup.addItems(withTitles: ["Local (llama.cpp)", "Google AI Studio"])
        backendPopup.target = self
        backendPopup.action = #selector(backendChanged)
        keyField.placeholderString = "Google AI Studio API key"
        keyField.delegate = self
        searchPopup.addItems(withTitles: SearchEngine.presets.map(\.name) + ["Custom"])
        searchPopup.target = self
        searchPopup.action = #selector(searchEngineChanged)
        searchField.placeholderString = "https://example.com/search?q=%s"
        searchField.font = .systemFont(ofSize: 11)
        searchField.delegate = self
        selectionCheckbox.target = self
        selectionCheckbox.action = #selector(selectionChanged)
        accessButton.bezelStyle = .inline
        accessButton.controlSize = .small
        accessButton.target = self
        accessButton.action = #selector(grantAccess)
        clearHistoryButton.bezelStyle = .inline
        clearHistoryButton.controlSize = .small
        clearHistoryButton.target = self
        clearHistoryButton.action = #selector(clearHistory)
        modelPopup.target = self
        modelPopup.action = #selector(modelChanged)
        loginCheckbox.target = self
        loginCheckbox.action = #selector(loginChanged)

        status.font = .systemFont(ofSize: 11)
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 2
        status.preferredMaxLayoutWidth = 340

        let credit = NSTextField(labelWithAttributedString: NSAttributedString(
            string: "Rates by Exchange Rate API",
            attributes: [.link: URL(string: "https://www.exchangerate-api.com")!,
                         .font: NSFont.systemFont(ofSize: 11)]))
        credit.isSelectable = true

        let grid = NSGridView(views: [
            [label("Shortcut:"), recorder],
            [label("Keyboard:"), inputPopup],
            [label("Convert to:"), currencyPopup],
            [label("AI:"), backendPopup],
            [label("AI model:"), modelPopup],
            [label("API key:"), keyField],
            [label("Search with:"), searchPopup],
            [NSGridCell.emptyContentView, searchField],
            [label("Selection:"), selectionCheckbox],
            [NSGridCell.emptyContentView, accessButton],
            [NSGridCell.emptyContentView, clearHistoryButton],
            [NSGridCell.emptyContentView, loginCheckbox],
            [NSGridCell.emptyContentView, status],
            [NSGridCell.emptyContentView, credit],
        ])
        grid.rowSpacing = 12
        grid.columnSpacing = 10
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        recorder.widthAnchor.constraint(equalToConstant: 160).isActive = true

        grid.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 30),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -30),
            content.widthAnchor.constraint(equalToConstant: 440),
            modelPopup.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
            keyField.widthAnchor.constraint(equalToConstant: 260),
            searchField.widthAnchor.constraint(equalToConstant: 300),
        ])
        window?.contentView = content
    }

    private func label(_ s: String) -> NSTextField {
        NSTextField(labelWithString: s)
    }

    private func setStatus(_ text: String?, isError: Bool) {
        status.stringValue = text ?? ""
        status.textColor = isError ? .systemRed : .secondaryLabelColor
        status.isHidden = text == nil
    }

    private func reloadCurrencies() {
        var codes = RatesStore.shared.codes
        codes.insert(Settings.defaultCurrency)
        currencyPopup.removeAllItems()
        currencyPopup.addItems(withTitles: codes.sorted())
        currencyPopup.selectItem(withTitle: Settings.defaultCurrency)
    }

    /// "Don't change" plus the enabled layouts; the item's representedObject is the source ID.
    private func reloadInputSources() {
        inputPopup.removeAllItems()
        inputPopup.addItem(withTitle: "Don't change")
        inputPopup.lastItem?.representedObject = ""
        for src in InputSource.available {
            inputPopup.addItem(withTitle: src.name)
            inputPopup.lastItem?.representedObject = src.id
        }
        let i = inputPopup.itemArray.firstIndex { $0.representedObject as? String == Settings.inputSource }
        inputPopup.selectItem(at: i ?? 0)
    }

    @objc private func inputSourceChanged() {
        Settings.inputSource = inputPopup.selectedItem?.representedObject as? String ?? ""
    }

    /// Models llama-server offers (the current choice stays listed even if it is off), or the Google models.
    private func reloadModels() {
        let google = Settings.aiBackend == .google
        keyField.isEnabled = google
        if google {
            modelPopup.removeAllItems()
            modelPopup.addItems(withTitles: Array(Set(Gemini.models + [Settings.googleModel])).sorted())
            modelPopup.selectItem(withTitle: Settings.googleModel)
            return
        }
        let current = Settings.aiModel
        modelPopup.removeAllItems()
        modelPopup.addItem(withTitle: current)
        LlamaServer.shared.listModels { [weak self] names in
            guard let self, Settings.aiBackend == .local else { return }
            var all = Set(names)
            all.insert(current)
            self.modelPopup.removeAllItems()
            self.modelPopup.addItems(withTitles: all.sorted())
            self.modelPopup.selectItem(withTitle: Settings.aiModel)
        }
    }

    @objc private func backendChanged() {
        Settings.aiBackend = backendPopup.indexOfSelectedItem == 1 ? .google : .local
        AI.backend.refreshStatus()
        reloadModels()
    }

    @objc private func modelChanged() {
        guard let name = modelPopup.titleOfSelectedItem else { return }
        if Settings.aiBackend == .google { Settings.googleModel = name } else { Settings.aiModel = name }
    }

    func controlTextDidChange(_ note: Notification) {
        if note.object as? NSTextField === keyField {
            Settings.googleAPIKey = keyField.stringValue
            Gemini.shared.refreshStatus()
        } else if note.object as? NSTextField === searchField, searchField.stringValue.contains("%s") {
            Settings.searchEngine = SearchEngine.forTemplate(searchField.stringValue)
            selectSearchPreset()
        }
    }

    private func reloadSearchEngine() {
        searchField.stringValue = Settings.searchEngine.template
        selectSearchPreset()
    }

    private func selectSearchPreset() {
        let i = SearchEngine.presets.firstIndex { $0.template == Settings.searchEngine.template }
        searchPopup.selectItem(at: i ?? SearchEngine.presets.count) // "Custom"
    }

    @objc private func searchEngineChanged() {
        let i = searchPopup.indexOfSelectedItem
        if SearchEngine.presets.indices.contains(i) {
            Settings.searchEngine = SearchEngine.presets[i]
            searchField.stringValue = Settings.searchEngine.template
        } else {
            window?.makeFirstResponder(searchField) // "Custom": edit the URL template
        }
    }

    @objc private func selectionChanged() {
        Settings.useSelection = selectionCheckbox.state == .on
        if Settings.useSelection, !Selection.isTrusted { Selection.requestAccess() }
        accessButton.isHidden = Selection.isTrusted || !Settings.useSelection
    }

    @objc private func grantAccess() {
        Selection.requestAccess()
    }

    @objc private func clearHistory() {
        AnswerHistory.shared.clear()
        setStatus("Answer history cleared.", isError: false)
    }

    @objc private func currencyChanged() {
        if let code = currencyPopup.titleOfSelectedItem { Settings.defaultCurrency = code }
    }

    @objc private func loginChanged() {
        do {
            try LoginItem.set(loginCheckbox.state == .on)
            setStatus(nil, isError: false)
        } catch {
            loginCheckbox.state = LoginItem.isEnabled ? .on : .off
            setStatus("Couldn't change login item: \(error.localizedDescription). " +
                      "Move Blink.app to /Applications or ~/Applications and try again.", isError: true)
        }
    }
}

/// Click, then press a key combination (with at least one of ⌘ ⌥ ⌃, or an F-key).
final class HotkeyRecorder: NSButton {
    var combo = Settings.hotkey { didSet { refreshTitle() } }
    var onCapture: (KeyCombo) -> Void = { _ in }
    var onRecordingChange: (Bool) -> Void = { _ in }

    private var monitor: Any?
    private var recording = false { didSet { refreshTitle(); onRecordingChange(recording) } }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(toggleRecording)
        refreshTitle()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func refreshTitle() {
        title = recording ? "Press shortcut…" : combo.displayString
    }

    @objc private func toggleRecording() {
        recording ? stop() : start()
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { self.stop(); return nil } // Esc cancels
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let label = KeyCombo.label(for: event)
            let isFunctionKey = label.count > 1 && label.hasPrefix("F")
            guard !flags.intersection([.command, .option, .control]).isEmpty || isFunctionKey else {
                NSSound.beep()
                return nil
            }
            let combo = KeyCombo(keyCode: UInt32(event.keyCode),
                                 modifiers: KeyCombo.carbonModifiers(from: flags),
                                 keyLabel: label)
            self.stop()
            self.combo = combo
            self.onCapture(combo)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { stop() }
        super.viewWillMove(toWindow: newWindow)
    }
}
