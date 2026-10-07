import AppKit
import BlinkCore

/// Searching the web with the engine picked in Settings (Startpage, Google, …).
enum WebSearch {
    static func open(_ query: String) {
        if let url = Settings.searchEngine.url(for: query) { NSWorkspace.shared.open(url) }
    }

    /// "Search Startpage for “…”" — offered when nothing else matches.
    static func item(_ query: String) -> ResultItem {
        let engine = Settings.searchEngine
        return ResultItem(title: "Search \(engine.name) for “\(query)”", subtitle: nil,
                          icon: .image(Icons.tile("magnifyingglass", .systemBlue)), actionHint: "Search",
                          score: 0, perform: { _ in open(query); return .hide })
    }
}
