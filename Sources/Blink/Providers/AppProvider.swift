import AppKit
import BlinkCore

/// Indexes .app bundles from the standard folders and launches them.
/// The index is a plain in-memory array (a few hundred entries), rebuilt in the
/// background when a watched folder changes.
final class AppProvider: Provider {
    struct App {
        let name: String
        let fileName: String? // set when it differs from the localized name
        let path: String
    }

    private var apps: [App] = []
    private var lastIndexed = Date.distantPast
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var pendingReindex: DispatchWorkItem?
    private let queue = DispatchQueue(label: "blink.app-index", qos: .userInitiated)

    private static var searchRoots: [(path: String, depth: Int)] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            ("/Applications", 3),
            ("/System/Applications", 2),
            ("/System/Library/CoreServices/Applications", 1),
            ("\(home)/Applications", 3),
        ]
    }

    init() {
        reindex()
        watchRoots()
    }

    func panelWillShow() {
        // Folder watchers only see top-level changes; a cheap periodic rescan covers nested ones.
        if Date().timeIntervalSince(lastIndexed) > 300 { reindex() }
    }

    func results(for query: String) -> [ResultItem] {
        guard !query.isEmpty else { return [] }
        let counts = Settings.launchCounts
        var out: [ResultItem] = []
        for app in apps {
            var best = FuzzyMatcher.score(query, app.name)
            if let alt = app.fileName, let s = FuzzyMatcher.score(query, alt) {
                best = max(best ?? s, s)
            }
            guard let score = best else { continue }
            let uses = Double(counts[app.path] ?? 0)
            out.append(ResultItem(
                title: app.name,
                subtitle: nil,
                icon: .file(app.path),
                actionHint: "Open",
                score: score + 15 * log2(1 + uses),
                id: app.path,
                perform: { [weak self] _ in
                    self?.launch(app)
                    return .hide
                }
            ))
        }
        return out
    }

    private func launch(_ app: App) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: config)
        var counts = Settings.launchCounts
        counts[app.path, default: 0] += 1
        Settings.launchCounts = counts
    }

    // MARK: - Indexing

    func reindex() {
        lastIndexed = Date()
        queue.async {
            let list = Self.scan()
            DispatchQueue.main.async { self.apps = list }
        }
    }

    private static func scan() -> [App] {
        let fm = FileManager.default
        var seenIDs = Set<String>()
        var seenPaths = Set<String>()
        var result: [App] = []

        func add(_ url: URL) {
            let path = url.path
            guard seenPaths.insert(url.resolvingSymlinksInPath().path).inserted else { return }
            let plist = NSDictionary(contentsOfFile: path + "/Contents/Info.plist")
            if let id = plist?["CFBundleIdentifier"] as? String {
                guard seenIDs.insert(id).inserted else { return }
            }
            if plist?["LSBackgroundOnly"] as? Bool == true { return }
            var name = fm.displayName(atPath: path)
            if name.hasSuffix(".app") { name.removeLast(4) }
            let file = url.deletingPathExtension().lastPathComponent
            result.append(App(name: name, fileName: file == name ? nil : file, path: path))
        }

        add(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"))
        for root in searchRoots {
            let rootURL = URL(fileURLWithPath: root.path)
            guard let e = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isDirectoryKey],
                                        options: [.skipsPackageDescendants])
            else { continue }
            for case let url as URL in e {
                // Not using .skipsHiddenFiles: /Applications/Safari.app is a hidden-flagged symlink.
                if url.lastPathComponent.hasPrefix(".") {
                    e.skipDescendants()
                } else if url.pathExtension == "app" {
                    add(url)
                    e.skipDescendants()
                } else if e.level >= root.depth {
                    e.skipDescendants()
                }
            }
        }
        return result
    }

    private func watchRoots() {
        for root in Self.searchRoots {
            let fd = open(root.path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
                                                                eventMask: [.write, .rename, .delete],
                                                                queue: .main)
            src.setEventHandler { [weak self] in self?.scheduleReindex() }
            src.setCancelHandler { close(fd) }
            src.resume()
            watchers.append(src)
        }
    }

    private func scheduleReindex() {
        pendingReindex?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reindex() }
        pendingReindex = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
}
