import AppKit
import BlinkCore
import Carbon.HIToolbox

/// Thin UserDefaults wrapper. Everything is also settable via `defaults write app.blink.launcher …`.
enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        migrateFromOllama()
        d.register(defaults: [
            "hotkeyKeyCode": kVK_Space,
            "hotkeyModifiers": optionKey,
            "hotkeyKeyLabel": "Space",
            "defaultCurrency": Locale.current.currency?.identifier ?? "USD",
            "aiModel": "gemma4-12b",
            "llamaHost": "http://127.0.0.1:8080",
            "aiBackend": AI.Kind.local.rawValue,
            "googleModel": Gemini.models[0],
            "searchEngine": SearchEngine.presets[0].template,
            "useSelection": true,
        ])
    }

    static var hotkey: KeyCombo {
        get {
            KeyCombo(keyCode: UInt32(d.integer(forKey: "hotkeyKeyCode")),
                     modifiers: UInt32(d.integer(forKey: "hotkeyModifiers")),
                     keyLabel: d.string(forKey: "hotkeyKeyLabel") ?? "?")
        }
        set {
            d.set(Int(newValue.keyCode), forKey: "hotkeyKeyCode")
            d.set(Int(newValue.modifiers), forKey: "hotkeyModifiers")
            d.set(newValue.keyLabel, forKey: "hotkeyKeyLabel")
        }
    }

    static var defaultCurrency: String {
        get { d.string(forKey: "defaultCurrency") ?? "USD" }
        set { d.set(newValue, forKey: "defaultCurrency") }
    }

    static var aiModel: String {
        get { d.string(forKey: "aiModel") ?? "gemma4-12b" }
        set { d.set(newValue, forKey: "aiModel") }
    }

    static var llamaHost: String { d.string(forKey: "llamaHost") ?? "http://127.0.0.1:8080" }

    /// Ollama → llama.cpp: model tags become llama-server preset names (`gemma4:12b` → `gemma4-12b`),
    /// and the old Ollama host is dropped.
    private static func migrateFromOllama() {
        if let model = d.string(forKey: "aiModel"), model.contains(":") {
            d.set(model.replacingOccurrences(of: ":", with: "-"), forKey: "aiModel")
        }
        d.removeObject(forKey: "ollamaHost")
    }

    static var aiBackend: AI.Kind {
        get { d.string(forKey: "aiBackend").flatMap(AI.Kind.init) ?? .local }
        set { d.set(newValue.rawValue, forKey: "aiBackend") }
    }

    static var googleModel: String {
        get { d.string(forKey: "googleModel") ?? Gemini.models[0] }
        set { d.set(newValue, forKey: "googleModel") }
    }

    /// Web search for ⇧↩ on answers and the "Search …" row: a URL template with `%s` for the query.
    static var searchEngine: SearchEngine {
        get { SearchEngine.forTemplate(d.string(forKey: "searchEngine") ?? SearchEngine.presets[0].template) }
        set { d.set(newValue.template, forKey: "searchEngine") }
    }

    /// Transforms work on the selected text when Accessibility access is granted.
    static var useSelection: Bool {
        get { d.bool(forKey: "useSelection") }
        set { d.set(newValue, forKey: "useSelection") }
    }

    /// Keyboard input source ID selected while the panel is open; empty leaves the layout alone.
    static var inputSource: String {
        get { d.string(forKey: "inputSource") ?? "" }
        set { d.set(newValue, forKey: "inputSource") }
    }

    /// Kept in the Keychain, not defaults; cached so requests don't hit the Keychain every time.
    private static var cachedGoogleKey: String?
    static var googleAPIKey: String {
        get {
            if let cachedGoogleKey { return cachedGoogleKey }
            let key = Keychain.get("googleAPIKey") ?? ""
            cachedGoogleKey = key
            return key
        }
        set {
            let key = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            Keychain.set(key, for: "googleAPIKey")
            cachedGoogleKey = key
        }
    }

    static var launchCounts: [String: Int] {
        get { d.dictionary(forKey: "launchCounts") as? [String: Int] ?? [:] }
        set { d.set(newValue, forKey: "launchCounts") }
    }

    static var didOnboard: Bool {
        get { d.bool(forKey: "didOnboard") }
        set { d.set(newValue, forKey: "didOnboard") }
    }
}

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier mask
    var keyLabel: String

    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + keyLabel
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func label(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
            kVK_DownArrow: "↓", kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
            kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9",
            kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        ]
        if let s = special[Int(event.keyCode)] { return s }
        return (event.charactersIgnoringModifiers ?? "?").uppercased()
    }
}
