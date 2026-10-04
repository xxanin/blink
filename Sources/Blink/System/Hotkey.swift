import Carbon.HIToolbox

/// System-wide hotkey via Carbon's RegisterEventHotKey.
/// Unlike CGEventTap this needs no Accessibility permission.
final class Hotkey {
    static let shared = Hotkey()

    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    fileprivate var action: (() -> Void)?

    /// Returns false if the combo is taken by another app (e.g. Spotlight/Raycast).
    @discardableResult
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> Bool {
        unregister()
        self.action = action
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x424C_4E4B) /* 'BLNK' */, id: 1)
        let status = RegisterEventHotKey(combo.keyCode, combo.modifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    private func installHandlerIfNeeded() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Hotkey.shared.action?()
            return noErr
        }, 1, &spec, nil, nil)
    }
}
