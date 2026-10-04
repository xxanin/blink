import AppKit
import Carbon.HIToolbox

/// Thin UserDefaults wrapper. Everything is also settable via `defaults write app.blink.launcher …`.
enum Settings {
    private static let d = UserDefaults.standard

    static func registerDefaults() {
        d.register(defaults: [
            "hotkeyKeyCode": kVK_Space,
            "hotkeyModifiers": optionKey,
            "hotkeyKeyLabel": "Space",
            "defaultCurrency": Locale.current.currency?.identifier ?? "USD",
            "aiModel": "gemma4:12b",
            "ollamaHost": "http://127.0.0.1:11434",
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
        get { d.string(forKey: "aiModel") ?? "gemma4:12b" }
        set { d.set(newValue, forKey: "aiModel") }
    }

    static var ollamaHost: String { d.string(forKey: "ollamaHost") ?? "http://127.0.0.1:11434" }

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
