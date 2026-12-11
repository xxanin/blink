import AppKit
import ApplicationServices
import os

private let log = Logger(subsystem: "io.github.xxanin.blink", category: "selection")

struct Selection {
    let text: String
    let editable: Bool
    let app: NSRunningApplication

    static var isTrusted: Bool { AXIsProcessTrusted() }
    static let defaultMaxLength = 12_000
    private static let messagingTimeout: Float = 0.15 // a hung app mustn't delay the panel
    private static let vKeyCode: CGKeyCode = 9
    private static let pasteDelay = 0.12
    // Time for the app to read the clipboard before the old contents go back.
    private static let restoreDelay = 0.6

    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    // Call before the panel takes focus.
    static func read(maxLength: Int = defaultMaxLength) -> Selection? {
        guard Settings.useSelection else { return nil }
        guard isTrusted else { log.notice("no Accessibility access"); return nil }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            log.notice("frontmost app is Blink or unknown"); return nil
        }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        // Electron apps only build their accessibility tree when asked to.
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)

        var focused: CFTypeRef?
        let focusResult = AXUIElementCopyAttributeValue(element, kAXFocusedUIElementAttribute as CFString, &focused)
        guard focusResult == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            log.notice("\(app.localizedName ?? "?", privacy: .public): no focused element (\(focusResult.rawValue))")
            return nil
        }
        let field = focused as! AXUIElement
        var value: CFTypeRef?
        let textResult = AXUIElementCopyAttributeValue(field, kAXSelectedTextAttribute as CFString, &value)
        guard textResult == .success, let text = value as? String,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.count <= maxLength else {
            log.notice("\(app.localizedName ?? "?", privacy: .public): no selected text (\(textResult.rawValue))")
            return nil
        }
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &settable)
        log.notice("\(app.localizedName ?? "?", privacy: .public): \(text.count) characters selected, editable: \(settable.boolValue)")
        return Selection(text: text, editable: settable.boolValue, app: app)
    }

    // Pasting rather than setting the AX value works in nearly every app and keeps the app's undo.
    func replace(with text: String) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ours = pasteboard.changeCount

        app.activate()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pasteDelay) {
            let source = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: Self.vKeyCode, keyDown: down)
                event?.flags = .maskCommand
                event?.post(tap: .cghidEventTap)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.restoreDelay) {
                guard pasteboard.changeCount == ours, !saved.isEmpty else { return }
                pasteboard.clearContents()
                pasteboard.writeObjects(saved.map { pairs in
                    let item = NSPasteboardItem()
                    for (type, data) in pairs { item.setData(data, forType: type) }
                    return item
                })
            }
        }
    }
}
