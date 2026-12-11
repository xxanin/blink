import AppKit
import BlinkCore
import Carbon.HIToolbox

enum Settings {
    private static let store = UserDefaults.standard

    private static let defaults: [String: Any] = [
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
    ]

    static func registerDefaults() {
        store.register(defaults: defaults)
    }

    private static func string(_ key: String) -> String {
        store.string(forKey: key) ?? defaults[key] as? String ?? ""
    }

    static var hotkey: KeyCombo {
        get {
            KeyCombo(keyCode: UInt32(store.integer(forKey: "hotkeyKeyCode")),
                     modifiers: UInt32(store.integer(forKey: "hotkeyModifiers")),
                     keyLabel: string("hotkeyKeyLabel"))
        }
        set {
            store.set(Int(newValue.keyCode), forKey: "hotkeyKeyCode")
            store.set(Int(newValue.modifiers), forKey: "hotkeyModifiers")
            store.set(newValue.keyLabel, forKey: "hotkeyKeyLabel")
        }
    }

    static var defaultCurrency: String {
        get { string("defaultCurrency") }
        set { store.set(newValue, forKey: "defaultCurrency") }
    }

    static var aiModel: String {
        get { string("aiModel") }
        set { store.set(newValue, forKey: "aiModel") }
    }

    static var llamaHost: String { string("llamaHost") }

    static var aiBackend: AI.Kind {
        get { store.string(forKey: "aiBackend").flatMap(AI.Kind.init) ?? .local }
        set { store.set(newValue.rawValue, forKey: "aiBackend") }
    }

    static var googleModel: String {
        get { string("googleModel") }
        set { store.set(newValue, forKey: "googleModel") }
    }

    static var searchEngine: SearchEngine {
        get { SearchEngine.forTemplate(string("searchEngine")) }
        set { store.set(newValue.template, forKey: "searchEngine") }
    }

    static var useSelection: Bool {
        get { store.bool(forKey: "useSelection") }
        set { store.set(newValue, forKey: "useSelection") }
    }

    static var inputSource: String {
        get { store.string(forKey: "inputSource") ?? "" }
        set { store.set(newValue, forKey: "inputSource") }
    }

    // Cached so requests don't hit the Keychain every time.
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

    // Read on every keystroke, so kept in memory.
    private(set) static var launchCounts: [String: Int] = store.dictionary(forKey: "launchCounts") as? [String: Int] ?? [:]

    static func recordLaunch(_ path: String) {
        launchCounts[path, default: 0] += 1
        store.set(launchCounts, forKey: "launchCounts")
    }

    static var didOnboard: Bool {
        get { store.bool(forKey: "didOnboard") }
        set { store.set(newValue, forKey: "didOnboard") }
    }
}

struct KeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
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
