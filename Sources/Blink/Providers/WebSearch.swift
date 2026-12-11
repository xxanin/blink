import AppKit
import BlinkCore

enum WebSearch {
    static func open(_ query: String) {
        if let url = Settings.searchEngine.url(for: query) { NSWorkspace.shared.open(url) }
    }

    static func item(_ query: String) -> ResultItem {
        let engine = Settings.searchEngine
        return ResultItem(title: "Search \(engine.name) for “\(query)”", subtitle: nil,
                          icon: .image(Icons.tile("magnifyingglass", .systemBlue)), actionHint: "Search",
                          score: 0, perform: { _ in open(query); return .hide })
    }
}
