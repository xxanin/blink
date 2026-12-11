import AppKit
import BlinkCore

/// System Settings panes (opened by URL) and system commands (lock, sleep, restart…).
final class SystemProvider: Provider {
    private struct Entry {
        let title: String
        let subtitle: String
        let keywords: [String]
        /// Drawn per result (from the icon cache) so it follows light/dark changes.
        let icon: () -> NSImage
        let hint: String
        let scoreFactor: Double
        let run: () -> Void
    }

    private lazy var entries: [Entry] = Self.panes.map { p in
        Entry(title: p.title, subtitle: p.anchor == nil ? "System Settings" : "Privacy & Security",
              keywords: p.keywords, icon: { Self.icon(for: p) }, hint: "Open", scoreFactor: 0.85,
              run: { Self.openPane(p.id, anchor: p.anchor) })
    } + Self.commands.map { c in
        Entry(title: c.title, subtitle: "System", keywords: c.keywords,
              icon: { Icons.tile(c.symbol, c.color) }, hint: c.hint, scoreFactor: 0.9, run: c.run)
    }

    func results(for query: String) -> [ResultItem] {
        guard query.count >= 2 else { return [] }
        return entries.compactMap { e in
            let scores = ([e.title] + e.keywords).compactMap { FuzzyMatcher.score(query, $0) }
            // Drop weak scattered matches ("saf" → "diSplAy oFf") — this list is long and noisy.
            guard let best = scores.max(), best >= 200 else { return nil }
            return ResultItem(title: e.title, subtitle: e.subtitle, icon: .image(e.icon()), actionHint: e.hint,
                              score: best * e.scoreFactor, id: e.title, perform: { _ in
                                  // Run after the panel is gone (matters for lock/sleep/screen saver).
                                  DispatchQueue.main.async(execute: e.run)
                                  return .hide
                              })
        }
    }

    // MARK: - Settings panes

    private struct Pane {
        let title: String
        let id: String
        let symbol: String
        let color: NSColor
        var keywords: [String] = []
        var anchor: String? = nil
    }

    private static func openPane(_ id: String, anchor: String?) {
        let url = "x-apple.systempreferences:\(id)" + (anchor.map { "?\($0)" } ?? "")
        // The async variant: plain open(_:) blocks the main thread on LaunchServices for ~130 ms, freezing the exit fade.
        if let u = URL(string: url) { NSWorkspace.shared.open(u, configuration: NSWorkspace.OpenConfiguration()) { _, _ in } }
    }

    private static let privacy = "com.apple.settings.PrivacySecurity.extension"

    /// The pane's own icon from System Settings; privacy sub-panes and unknown panes get a symbol tile.
    private static func icon(for p: Pane) -> NSImage {
        guard p.anchor == nil, let path = paneBundles[p.id] else { return Icons.tile(p.symbol, p.color) }
        return Icons.file(path)
    }

    /// Settings pane bundle id → its .appex (file names don't follow from the ids).
    private static let paneBundles: [String: String] = {
        let dir = "/System/Library/ExtensionKit/Extensions"
        var map: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".appex") {
            let path = "\(dir)/\(name)"
            guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist"),
                  let id = info["CFBundleIdentifier"] as? String,
                  info["CFBundleIcons"] != nil || info["CFBundleIconName"] != nil || info["CFBundleIconFile"] != nil
            else { continue }
            map[id] = path
        }
        return map
    }()

    private static let panes: [Pane] = [
        Pane(title: "Wi-Fi", id: "com.apple.wifi-settings-extension", symbol: "wifi", color: .systemBlue,
             keywords: ["wifi", "wireless"]),
        Pane(title: "Bluetooth", id: "com.apple.BluetoothSettings", symbol: "antenna.radiowaves.left.and.right",
             color: .systemBlue, keywords: ["bt", "airpods", "headphones"]),
        Pane(title: "Network", id: "com.apple.Network-Settings.extension", symbol: "network", color: .systemBlue,
             keywords: ["ethernet", "dns", "proxy", "firewall", "ip address"]),
        Pane(title: "VPN", id: "com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension", symbol: "lock.shield.fill",
             color: .systemBlue),
        Pane(title: "Notifications", id: "com.apple.Notifications-Settings.extension", symbol: "bell.badge.fill",
             color: .systemRed),
        Pane(title: "Sound", id: "com.apple.Sound-Settings.extension", symbol: "speaker.wave.2.fill", color: .systemPink,
             keywords: ["volume", "audio", "output", "input", "microphone", "alert sound"]),
        Pane(title: "Focus", id: "com.apple.Focus-Settings.extension", symbol: "moon.fill", color: .systemIndigo,
             keywords: ["do not disturb", "dnd"]),
        Pane(title: "Screen Time", id: "com.apple.Screen-Time-Settings.extension", symbol: "hourglass",
             color: .systemIndigo),
        Pane(title: "General", id: "com.apple.systempreferences.GeneralSettings", symbol: "gearshape.fill",
             color: .systemGray),
        Pane(title: "About This Mac", id: "com.apple.SystemProfiler.AboutExtension", symbol: "info.circle.fill",
             color: .systemGray, keywords: ["about", "serial number", "model", "macos version", "specs"]),
        Pane(title: "Software Update", id: "com.apple.Software-Update-Settings.extension",
             symbol: "arrow.triangle.2.circlepath", color: .systemGray, keywords: ["update", "upgrade"]),
        Pane(title: "Storage", id: "com.apple.settings.Storage", symbol: "internaldrive.fill", color: .systemGray,
             keywords: ["disk space", "free space"]),
        Pane(title: "AirDrop & Handoff", id: "com.apple.AirDrop-Handoff-Settings.extension",
             symbol: "dot.radiowaves.up.forward", color: .systemBlue, keywords: ["airdrop", "handoff", "airplay receiver"]),
        Pane(title: "Login Items & Extensions", id: "com.apple.LoginItems-Settings.extension", symbol: "list.bullet",
             color: .systemGray, keywords: ["login items", "startup", "launch at login", "extensions"]),
        Pane(title: "Language & Region", id: "com.apple.Localization-Settings.extension", symbol: "globe",
             color: .systemBlue, keywords: ["language", "region", "locale", "date format"]),
        Pane(title: "Date & Time", id: "com.apple.Date-Time-Settings.extension", symbol: "clock.fill",
             color: .systemGray, keywords: ["time zone", "clock"]),
        Pane(title: "Sharing", id: "com.apple.Sharing-Settings.extension", symbol: "person.2.wave.2.fill",
             color: .systemGray, keywords: ["file sharing", "screen sharing", "remote login", "ssh", "computer name", "hostname"]),
        Pane(title: "Time Machine", id: "com.apple.Time-Machine-Settings.extension", symbol: "clock.arrow.circlepath",
             color: .systemGreen, keywords: ["backup"]),
        Pane(title: "Startup Disk", id: "com.apple.Startup-Disk-Settings.extension", symbol: "internaldrive",
             color: .systemGray),
        Pane(title: "Transfer or Reset", id: "com.apple.Transfer-Reset-Settings.extension",
             symbol: "arrow.counterclockwise", color: .systemGray, keywords: ["erase", "factory reset"]),
        Pane(title: "Appearance", id: "com.apple.Appearance-Settings.extension", symbol: "circle.lefthalf.filled",
             color: .darkGray, keywords: ["dark mode", "light mode", "theme", "accent color"]),
        Pane(title: "Accessibility", id: "com.apple.Accessibility-Settings.extension", symbol: "accessibility",
             color: .systemBlue, keywords: ["zoom", "voiceover", "reduce motion", "reduce transparency"]),
        Pane(title: "Control Center", id: "com.apple.ControlCenter-Settings.extension", symbol: "switch.2",
             color: .systemGray, keywords: ["menu bar"]),
        Pane(title: "Siri", id: "com.apple.Siri-Settings.extension", symbol: "waveform", color: .systemPurple,
             keywords: ["apple intelligence"]),
        Pane(title: "Spotlight", id: "com.apple.Spotlight-Settings.extension", symbol: "magnifyingglass",
             color: .systemGray),
        Pane(title: "Privacy & Security", id: privacy, symbol: "hand.raised.fill", color: .systemBlue,
             keywords: ["privacy", "security", "permissions", "filevault", "gatekeeper"]),
        Pane(title: "Desktop & Dock", id: "com.apple.Desktop-Settings.extension", symbol: "dock.rectangle",
             color: .systemGray, keywords: ["dock", "stage manager", "hot corners", "mission control", "widgets"]),
        Pane(title: "Displays", id: "com.apple.Displays-Settings.extension", symbol: "display", color: .systemBlue,
             keywords: ["monitor", "resolution", "night shift", "brightness", "true tone"]),
        Pane(title: "Wallpaper", id: "com.apple.Wallpaper-Settings.extension", symbol: "photo.fill", color: .systemCyan,
             keywords: ["background"]),
        Pane(title: "Screen Saver", id: "com.apple.ScreenSaver-Settings.extension", symbol: "tv", color: .systemCyan),
        Pane(title: "Battery", id: "com.apple.Battery-Settings.extension", symbol: "battery.100", color: .systemGreen,
             keywords: ["energy", "power", "low power mode"]),
        Pane(title: "Lock Screen Settings", id: "com.apple.Lock-Screen-Settings.extension", symbol: "lock.fill",
             color: .systemGray, keywords: ["require password", "screen lock"]),
        Pane(title: "Touch ID & Password", id: "com.apple.Touch-ID-Settings.extension", symbol: "touchid",
             color: .systemRed, keywords: ["fingerprint", "password"]),
        Pane(title: "Users & Groups", id: "com.apple.Users-Groups-Settings.extension", symbol: "person.2.fill",
             color: .systemGray, keywords: ["accounts", "guest user"]),
        Pane(title: "Internet Accounts", id: "com.apple.Internet-Accounts-Settings.extension", symbol: "at",
             color: .systemBlue, keywords: ["mail accounts", "google account"]),
        Pane(title: "Apple Account", id: "com.apple.systempreferences.AppleIDSettings",
             symbol: "person.crop.circle.fill", color: .systemGray, keywords: ["icloud", "apple id"]),
        Pane(title: "Wallet & Apple Pay", id: "com.apple.WalletSettingsExtension", symbol: "wallet.pass.fill",
             color: .darkGray, keywords: ["apple pay", "cards"]),
        Pane(title: "Keyboard", id: "com.apple.Keyboard-Settings.extension", symbol: "keyboard", color: .systemGray,
             keywords: ["keyboard shortcuts", "input sources", "dictation", "key repeat"]),
        Pane(title: "Trackpad", id: "com.apple.Trackpad-Settings.extension", symbol: "hand.point.up.left.fill",
             color: .systemGray, keywords: ["gestures", "tap to click"]),
        Pane(title: "Mouse", id: "com.apple.Mouse-Settings.extension", symbol: "computermouse.fill",
             color: .systemGray, keywords: ["scroll direction", "tracking speed"]),
        Pane(title: "Printers & Scanners", id: "com.apple.Print-Scan-Settings.extension", symbol: "printer.fill",
             color: .systemGray),
        // Privacy sub-panes
        Pane(title: "Full Disk Access", id: privacy, symbol: "externaldrive.fill", color: .systemBlue,
             anchor: "Privacy_AllFiles"),
        Pane(title: "Screen Recording", id: privacy, symbol: "record.circle", color: .systemRed,
             keywords: ["screen capture", "screen sharing permission"], anchor: "Privacy_ScreenCapture"),
        Pane(title: "Accessibility Access", id: privacy, symbol: "accessibility", color: .systemBlue,
             keywords: ["accessibility permission"], anchor: "Privacy_Accessibility"),
        Pane(title: "Input Monitoring", id: privacy, symbol: "keyboard.badge.eye", color: .systemGray,
             keywords: ["keylogging permission"], anchor: "Privacy_ListenEvent"),
        Pane(title: "Camera Access", id: privacy, symbol: "camera.fill", color: .systemGreen,
             anchor: "Privacy_Camera"),
        Pane(title: "Microphone Access", id: privacy, symbol: "mic.fill", color: .systemOrange,
             anchor: "Privacy_Microphone"),
        Pane(title: "Location Services", id: privacy, symbol: "location.fill", color: .systemBlue,
             keywords: ["gps"], anchor: "Privacy_LocationServices"),
        Pane(title: "Automation Permissions", id: privacy, symbol: "gearshape.2.fill", color: .systemGray,
             keywords: ["apple events"], anchor: "Privacy_Automation"),
        Pane(title: "Files & Folders Access", id: privacy, symbol: "folder.fill", color: .systemBlue,
             anchor: "Privacy_FilesAndFolders"),
    ]

    // MARK: - Commands

    private struct Command {
        let title: String
        let symbol: String
        let color: NSColor
        var keywords: [String] = []
        var hint = "Run"
        let run: () -> Void
    }

    private static let commands: [Command] = [
        Command(title: "Lock Screen", symbol: "lock.fill", color: .systemGray, keywords: ["lock"], run: lockScreen),
        Command(title: "Sleep", symbol: "moon.zzz.fill", color: .systemIndigo, keywords: ["suspend"],
                run: { run("/usr/bin/pmset", "sleepnow") }),
        Command(title: "Sleep Displays", symbol: "display", color: .systemIndigo, keywords: ["screen off", "display off"],
                run: { run("/usr/bin/pmset", "displaysleepnow") }),
        Command(title: "Start Screen Saver", symbol: "tv", color: .systemCyan,
                run: { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")) }),
        // These loginwindow events show the standard macOS confirmation dialog.
        Command(title: "Restart", symbol: "arrow.clockwise", color: .systemOrange, keywords: ["reboot"], hint: "Restart…",
                run: { appleScript("tell application \"loginwindow\" to «event aevtrrst»") }),
        Command(title: "Shut Down", symbol: "power", color: .systemRed, keywords: ["shutdown", "power off", "turn off"],
                hint: "Shut Down…", run: { appleScript("tell application \"loginwindow\" to «event aevtrsdn»") }),
        Command(title: "Log Out", symbol: "rectangle.portrait.and.arrow.right", color: .systemGray,
                keywords: ["logout", "sign out"], hint: "Log Out…",
                run: { appleScript("tell application \"loginwindow\" to «event aevtlogo»") }),
        Command(title: "Empty Trash", symbol: "trash.fill", color: .systemGray, keywords: ["bin"], hint: "Empty…",
                run: emptyTrash),
        Command(title: "Eject All Disks", symbol: "eject.fill", color: .systemGray, keywords: ["unmount"],
                run: { appleScript("tell application \"Finder\" to eject (every disk whose ejectable is true)") }),
        Command(title: "Toggle Dark Mode", symbol: "circle.lefthalf.filled", color: .darkGray,
                keywords: ["dark mode", "light mode", "appearance"],
                run: {
                    appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
                }),
    ]

    private static func run(_ path: String, _ args: String...) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        try? p.run()
    }

    /// Same call the menu bar's Lock Screen item uses (private login.framework).
    private static func lockScreen() {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
              let sym = dlsym(handle, "SACLockScreenImmediate") else {
            run("/usr/bin/pmset", "displaysleepnow")
            return
        }
        typealias LockFn = @convention(c) () -> Int32
        _ = unsafeBitCast(sym, to: LockFn.self)()
    }

    private static func emptyTrash() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Empty the Trash?"
        alert.informativeText = "Items in the Trash will be deleted immediately. You can't undo this."
        alert.addButton(withTitle: "Empty Trash")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        appleScript("tell application \"Finder\" to empty trash")
    }

    /// Runs AppleScript; explains how to grant Automation permission if macOS refused it.
    private static func appleScript(_ source: String) {
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error, let code = error[NSAppleScript.errorNumber] as? Int else { return }
        if code == -128 { return } // user cancelled the confirmation dialog
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        if code == -1743 {
            alert.messageText = "Blink isn't allowed to control this app"
            alert.informativeText = "Allow Blink in System Settings → Privacy & Security → Automation."
            alert.addButton(withTitle: "Open Settings")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() == .alertFirstButtonReturn { openPane(privacy, anchor: "Privacy_Automation") }
        } else {
            alert.messageText = "Command failed"
            alert.informativeText = error[NSAppleScript.errorMessage] as? String ?? "Error \(code)"
            alert.runModal()
        }
    }

    /// Debug: SF Symbols that don't exist on this macOS (would render as empty tiles).
    static func missingSymbols() -> [String] {
        (panes.map(\.symbol) + commands.map(\.symbol)).filter {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil
        }
    }

    /// Debug: panes falling back to a symbol tile because no Settings extension was found.
    static func panesWithoutIcon() -> [String] {
        panes.filter { $0.anchor == nil && paneBundles[$0.id] == nil }.map(\.title)
    }
}
