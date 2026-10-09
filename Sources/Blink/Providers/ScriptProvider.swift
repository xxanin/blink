import AppKit
import BlinkCore

struct Script {
    let path: String
    let header: ScriptHeader
    let modified: Date

    var title: String { header.title }
    var fileName: String { (path as NSString).lastPathComponent }
}

/// Executables in ~/.config/blink/scripts (symlinks too), described by their header comments.
/// The folder is rescanned in the background whenever the panel opens; only changed files are re-read.
final class ScriptProvider: Provider {
    static let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/blink/scripts").path

    private var scripts: [Script] = []
    private let queue = DispatchQueue(label: "blink.script-index", qos: .userInitiated)

    init() {
        rescan()
        ScriptRunner.loadShellPath()
    }

    func panelWillShow() { rescan() }

    func results(for query: String) -> [ResultItem] {
        guard !query.isEmpty else { return [] }
        let counts = Settings.launchCounts
        return scripts.compactMap { script in
            let names = [script.title, script.fileName] + script.header.keywords
            guard let best = names.compactMap({ FuzzyMatcher.score(query, $0) }).max() else { return nil }
            let uses = Double(counts[script.path] ?? 0)
            return ResultItem(
                title: script.title,
                subtitle: script.fileName,
                icon: .image(Self.icon(script)),
                actionHint: script.header.mode == .output ? "Show" : "Run",
                score: best + 15 * log2(1 + uses),
                id: script.path,
                perform: { _ in
                    var counts = Settings.launchCounts
                    counts[script.path, default: 0] += 1
                    Settings.launchCounts = counts
                    return .script(script)
                }
            )
        }
    }

    static func icon(_ script: Script) -> NSImage {
        let symbol = script.header.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil ? $0 : nil }
        return Icons.tile(symbol ?? "terminal.fill", script.header.color.flatMap { colors[$0] } ?? .systemGray)
    }

    private static let colors: [String: NSColor] = [
        "red": .systemRed, "orange": .systemOrange, "yellow": .systemYellow, "green": .systemGreen,
        "mint": .systemMint, "teal": .systemTeal, "cyan": .systemCyan, "blue": .systemBlue,
        "indigo": .systemIndigo, "purple": .systemPurple, "pink": .systemPink, "brown": .systemBrown,
        "gray": .systemGray,
    ]

    // MARK: - Indexing

    private func rescan() {
        let known = Dictionary(scripts.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        queue.async {
            let list = Self.scan(reusing: known)
            DispatchQueue.main.async { self.scripts = list }
        }
    }

    private static func scan(reusing known: [String: Script]) -> [Script] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder) else { return [] }
        return names.sorted().compactMap { name in
            guard !name.hasPrefix(".") else { return nil }
            let path = folder + "/" + name
            guard fm.isExecutableFile(atPath: path),
                  let attrs = try? fm.attributesOfItem(atPath: (path as NSString).resolvingSymlinksInPath),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let modified = attrs[.modificationDate] as? Date
            else { return nil }
            if let old = known[path], old.modified == modified { return old }
            return Script(path: path, header: ScriptHeader.parse(head(path), fileName: name), modified: modified)
        }
    }

    /// The header is at the top; 4 KB covers it without reading whole files.
    private static func head(_ path: String) -> String {
        guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? handle.close() }
        return String(decoding: handle.readData(ofLength: 4096), as: UTF8.self)
    }
}
