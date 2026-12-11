import AppKit
import BlinkCore

final class FileProvider: Provider {
    private struct Entry {
        let path: String
        let name: String
        // Lowercased letters and digits only: "Q3 Report - v2" -> "q3reportv2".
        let key: [UInt8]
        let isFolder: Bool
        let depth: Int
        let modified: TimeInterval
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    private static let fileRoots = ["Downloads", "Desktop", "Documents", "notes", "images", "videos",
                                    "Music", "Pictures", "Movies"].map { home + "/" + $0 }
    private static let folderDepth = 4
    private static let fileDepth = 16
    // Build output, dependencies, caches and app data: never what you're looking for, and far bigger than the rest.
    private static let skipped: Set<String> = ["Library", "node_modules", "build", "target", "dist", "venv",
                                               "__pycache__", "site-packages", "Pods", "DerivedData",
                                               "CapCut", "JianyingPro", "Bottles"]
    private static let staleAfter: TimeInterval = 60
    private static let expectedEntries = 24_000
    private static let unmatchedNameScore = 100.0
    private static let folderBonus = 40.0
    private static let depthPenalty = 12.0
    private static let recencyDays = 30.0
    private static let maxRecencyBonus = 30.0
    private static let useWeight = 15.0
    private static let secondsPerDay = 86_400.0
    private static let placeScore = 1000.0
    private static let recentDownloadScore = 900.0
    private static let recentDownloadCount = 5
    private static let downloadsDepth = 2

    private var entries: [Entry] = []
    private var indexed = Date.distantPast
    private var indexing = false
    private let queue = DispatchQueue(label: "blink.file-index", qos: .userInitiated)

    init() { refreshIfStale() }

    var indexedCount: Int? { indexed == .distantPast ? nil : entries.count }

    func refreshIfStale() {
        guard !indexing, Date().timeIntervalSince(indexed) > Self.staleAfter else { return }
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
        // Every typed word must appear in the name as is: scattered-letter matches are noise in a list this long.
        let words = q.split(separator: " ").map { Self.key(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        let counts = Settings.launchCounts
        let now = Date().timeIntervalSince1970
        return entries.filter { e in words.allSatisfy { Self.contains(e.key, $0) } }.map { e in
            item(e, score: Self.rank(e, query: q, uses: Double(counts[e.path] ?? 0), now: now))
        }
    }

    private static func rank(_ e: Entry, query: String, uses: Double, now: TimeInterval) -> Double {
        let nameScore = FuzzyMatcher.score(query, e.name) ?? unmatchedNameScore
        let days = (now - e.modified) / secondsPerDay
        let recency = days < recencyDays ? maxRecencyBonus * (1 - days / recencyDays) : 0
        return nameScore + (e.isFolder ? folderBonus : 0) - Double(e.depth) * depthPenalty + recency
            + useWeight * log2(1 + uses)
    }

    private func places() -> [ResultItem] {
        let fixed = ["Downloads", "Desktop", "Documents", "Applications"].map { Self.home + "/" + $0 }
            + ["/Applications", Self.home]
        let fm = FileManager.default
        let folders = fixed.filter { fm.fileExists(atPath: $0) }.enumerated().map { i, path in
            item(Entry(path: path, name: fm.displayName(atPath: path), key: [], isFolder: true, depth: 0, modified: 0),
                 score: Self.placeScore - Double(i), subtitle: Self.abbreviate(path))
        }
        let downloads = Self.home + "/Downloads/"
        let recent = entries.filter { !$0.isFolder && $0.path.hasPrefix(downloads) && $0.depth == Self.downloadsDepth }
            .sorted { $0.modified > $1.modified }
            .prefix(Self.recentDownloadCount)
            .enumerated().map { i, e in item(e, score: Self.recentDownloadScore - Double(i)) }
        return folders + recent
    }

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
                Settings.recordLaunch(e.path)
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

    private static func scan() -> [Entry] {
        var out: [Entry] = []
        out.reserveCapacity(expectedEntries)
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
