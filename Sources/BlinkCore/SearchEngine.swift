import Foundation

public struct SearchEngine: Equatable, Sendable {
    public let name: String
    public let template: String

    public init(name: String, template: String) {
        self.name = name
        self.template = template
    }

    public static let presets: [SearchEngine] = [
        SearchEngine(name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchEngine(name: "Startpage", template: "https://www.startpage.com/do/search?q=%s"),
        SearchEngine(name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        SearchEngine(name: "Bing", template: "https://www.bing.com/search?q=%s"),
        SearchEngine(name: "Kagi", template: "https://kagi.com/search?q=%s"),
        SearchEngine(name: "Ecosia", template: "https://www.ecosia.org/search?q=%s"),
        SearchEngine(name: "Brave", template: "https://search.brave.com/search?q=%s"),
    ]

    public static func forTemplate(_ template: String) -> SearchEngine {
        if let preset = presets.first(where: { $0.template == template }) { return preset }
        let host = URL(string: template.replacingOccurrences(of: "%s", with: "q"))?.host ?? "Web"
        let wwwPrefix = "www."
        let name = host.hasPrefix(wwwPrefix) ? String(host.dropFirst(wwwPrefix.count)) : host
        return SearchEngine(name: name, template: template)
    }

    public func url(for query: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard template.contains("%s"),
              let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: template.replacingOccurrences(of: "%s", with: encoded))
    }
}
