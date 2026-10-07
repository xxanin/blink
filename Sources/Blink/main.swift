import AppKit

if CommandLine.arguments.dropFirst().first == "--menu" {
    Menu.runClient(Array(CommandLine.arguments.dropFirst(2)))
}

let app = NSApplication.shared

let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory) // no Dock icon, no menu bar
app.run()
