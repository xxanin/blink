import AppKit
import BlinkCore

/// `f` mode: folders around the home folder (4 levels deep) and files in the everyday folders,
/// matched by name. No Spotlight: a flat in-memory index (~20k entries), rebuilt in the background
/// when file search starts and the index is over a minute old, so results are instant and predictable.
final class FileProvider: Provider {
    private struct Entry {
        let path: String
        let name: String
        /// Lowercased letters and digits of the name ("Q3 Report - v2" → "q3reportv2"), for the substring check.
        let key: [UInt8]
        let isFolder: Bool
        let depth: Int
        let modified: TimeInterval
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    /// Files are indexed only here; elsewhere (projects…) just folders.
    private static let fileRoots = ["Downloads", "Desktop", "Documents", "notes", "images", "videos",
                                    "Music", "Pictures", "Movies"].map { home + "/" + $0 }
    private static let folderDepth = 4
    /// Inside the file folders depth doesn't matter (taxes/2025/x.pdf); this only stops runaway trees.
    private static let fileDepth = 16
    /// Build output, dependencies, caches and app data (video editor projects, Wine prefixes): never what you're
    /// looking for, and together far bigger than everything else.
    private static let skipped: Set<String> = ["Library", "node_modules", "build", "target", "dist", "venv",
                                               "__pycache__", "site-packages", "Pods", "DerivedData",
                                               "CapCut", "JianyingPro", "Bottles"]

    private var entries: [Entry] = []
    private var indexed = Date.distantPast
    private var indexing = false
    private let queue = DispatchQueue(label: "blink.file-index", qos: .userInitiated)

    init() { refreshIfStale() }

    /// Entries in the index, nil until the first scan finishes (used by --selftest).
    var indexedCount: Int? { indexed == .distantPast ? nil : entries.count }

    func refreshIfStale() {
        guard !indexing, Date().timeIntervalSince(indexed) > 60 else { return }
        indexing = true
        queue.async {
            let list = Self.scan()
            DispatchQueue.main.async {
                self.entries = list
                self.indexed = Date()
                self.indexing = false
            }
        }
    }

    func results(for query: String) -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return places() }
        // Every typed word must appear in the name as is (ignoring case and separators): no scattered-letter
        // matches, which are noise in a list this long. The fuzzy score only orders what's left.
        let words = q.split(separator: " ").map { Self.key(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        let counts = Settings.launchCounts
        let now = Date().timeIntervalSince1970
        var out: [ResultItem] = []
        for e in entries where words.allSatisfy({ Self.contains(e.key, $0) }) {
            let score = FuzzyMatcher.score(q, e.name) ?? 100
            let days = (now - e.modified) / 86400
            let recency = days < 30 ? 30 * (1 - days / 30) : 0
            let uses = Double(counts[e.path] ?? 0)
            out.append(item(e, score: score + (e.isFolder ? 40 : 0) - Double(e.depth) * 12 + recency
                            + 15 * log2(1 + uses)))
        }
        return out
    }

    /// `f` with nothing typed yet: the usual places, then the newest downloads.
    private func places() -> [ResultItem] {
        let fixed = ["Downloads", "Desktop", "Documents", "Applications"].map { Self.home + "/" + $0 }
            + ["/Applications", Self.home]
        let fm = FileManager.default
        let folders = fixed.filter { fm.fileExists(atPath: $0) }.enumerated().map { i, path in
            item(Entry(path: path, name: fm.displayName(atPath: path), key: [], isFolder: true, depth: 0, modified: 0),
                 score: 1000 - Double(i), subtitle: Self.abbreviate(path))
        }
        let downloads = Self.home + "/Downloads/"
        let recent = entries.filter { !$0.isFolder && $0.path.hasPrefix(downloads) && $0.depth == 2 }
            .sorted { $0.modified > $1.modified }
            .prefix(5)
            .enumerated().map { i, e in item(e, score: 900 - Double(i)) }
        return folders + recent
    }

    /// The subtitle defaults to the folder the entry is in.
    private func item(_ e: Entry, score: Double, subtitle: String? = nil) -> ResultItem {
        let parent = (e.path as NSString).deletingLastPathComponent
        return ResultItem(
            title: e.name,
            subtitle: subtitle ?? Self.abbreviate(parent),
            icon: .file(e.path),
            actionHint: "Open · ⇧↩ Reveal",
            score: score,
            id: e.path,
            perform: { reveal in
                let url = URL(fileURLWithPath: e.path)
                if reveal {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                } else {
                    NSWorkspace.shared.open(url)
                }
                var counts = Settings.launchCounts
                counts[e.path, default: 0] += 1
                Settings.launchCounts = counts
                return .hide
            }
        )
    }

    private static func abbreviate(_ path: String) -> String {
        path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private static func key(_ s: String) -> [UInt8] {
        Array(String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }).utf8)
    }

    private static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        guard needle.count <= hay.count else { return false }
        outer: for start in 0...(hay.count - needle.count) {
            for j in 0..<needle.count where hay[start + j] != needle[j] { continue outer }
            return true
        }
        return false
    }

    // MARK: - Indexing

    private static func scan() -> [Entry] {
        var out: [Entry] = []
        out.reserveCapacity(24_000)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: home), includingPropertiesForKeys: keys,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        for case let url as URL in e {
            let name = url.lastPathComponent
            let level = e.level
            if skipped.contains(name) {
                e.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isFolder = values?.isDirectory == true && values?.isPackage != true
            let path = url.path
            let inFileRoot = fileRoots.contains { path.hasPrefix($0 + "/") || path == $0 }
            if isFolder {
                if level >= (inFileRoot ? fileDepth : folderDepth) { e.skipDescendants() }
            } else if !inFileRoot {
                continue
            }
            out.append(Entry(path: path, name: name, key: key(name), isFolder: isFolder,
                             depth: level, modified: values?.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        out.append(Entry(path: "/Applications", name: "Applications", key: Array("applications".utf8),
                         isFolder: true, depth: 1, modified: 0))
        return out
    }
}
