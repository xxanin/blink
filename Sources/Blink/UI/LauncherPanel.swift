import AppKit

/// Borderless, non-activating floating panel (Spotlight-style): it takes keyboard focus
/// without activating Blink, so the app you were in stays frontmost underneath.
final class LauncherPanel: NSPanel {
    /// Handles ⌘-shortcuts before the default chain (there is no visible main menu).
    var keyEquivalentHandler: ((NSEvent) -> Bool)?
    /// Esc when focus isn't in the search field (e.g. after selecting answer text).
    var cancelHandler: (() -> Void)?

    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // drawn by CardShell unless the shell leaves it to the window
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { true }

    /// Spotlight's window keeps the active glass look whatever the key state, which is what draws the
    /// glass's lit rim, and AppKit would otherwise switch looks as the panel becomes key mid-animation.
    @objc func _hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
    /// Spotlight's window shadow style: a crisp dark outline and a soft shadow, mostly below.
    @objc func shadowOptions() -> UInt { 1 }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        cancelHandler?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if keyEquivalentHandler?(event) == true { return true }
        // Standard text editing shortcuts — normally provided by the Edit menu.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers {
            let action: Selector? = switch key {
            case "x": #selector(NSText.cut(_:))
            case "c": #selector(NSText.copy(_:))
            case "v": #selector(NSText.paste(_:))
            case "a": #selector(NSText.selectAll(_:))
            case "z": Selector(("undo:"))
            default: nil
            }
            if let action, NSApp.sendAction(action, to: nil, from: self) { return true }
        }
        return super.performKeyEquivalent(with: event)
    }
}
