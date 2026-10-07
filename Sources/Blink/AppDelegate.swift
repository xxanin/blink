import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var launcher: LauncherController!
    private lazy var settings = SettingsWindowController()
    private let menuServer = MenuServer()

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--selftest") { SelfTest.run() }
        if CommandLine.arguments.contains("--check-access") {
            // Run via `open -n Blink.app --args --check-access` so macOS checks Blink's own permission.
            let line = "accessibility: \(Selection.isTrusted)\n"
            try? line.write(toFile: NSTemporaryDirectory() + "blink-access.txt", atomically: true, encoding: .utf8)
            exit(0)
        }
        Settings.registerDefaults()
        NSApp.mainMenu = Self.makeMainMenu()

        RatesStore.shared.loadCache()
        RatesStore.shared.refreshIfStale()

        launcher = LauncherController()
        launcher.onOpenSettings = { [weak self] in self?.settings.present() }
        menuServer.onRequest = { [weak self] prompt, options, reply in
            guard let self else { return reply(nil) }
            self.launcher.presentMenu(prompt: prompt, options: options, reply: reply)
        }
        menuServer.start()

        settings.onHotkeyChange = { [weak self] in self?.registerHotkey($0) ?? false }
        settings.onRecordingChange = { [weak self] recording in
            // Free the current shortcut while recording so it can be re-pressed.
            if recording { Hotkey.shared.unregister() } else { self?.registerHotkey(Settings.hotkey) }
        }

        let combo = Settings.hotkey
        if !registerHotkey(combo) {
            settings.present(message: "\(combo.displayString) is already used by another app " +
                             "(Spotlight or Raycast?). Pick a different shortcut.")
        } else if !Settings.didOnboard {
            Settings.didOnboard = true
            launcher.show()
        }
    }

    /// Opening Blink.app while it's already running shows the launcher.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        launcher.show()
        return false
    }

    @discardableResult
    private func registerHotkey(_ combo: KeyCombo) -> Bool {
        Hotkey.shared.register(combo) { [weak self] in self?.launcher.toggle() }
    }

    /// Invisible (LSUIElement) but gives the Settings window ⌘W / ⌘Q / text editing shortcuts.
    private static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Blink", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        return main
    }
}
