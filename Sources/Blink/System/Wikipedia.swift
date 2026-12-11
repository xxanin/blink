import Foundation

enum Wikipedia {
    private static let api = URL(string: "https://en.wikipedia.org/w/api.php")!
    private static let requestTimeout: TimeInterval = 8

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = requestTimeout
        // Wikimedia asks API clients to identify themselves.
        c.httpAdditionalHeaders = ["User-Agent": "Blink/1.0 (personal macOS launcher)"]
        return URLSession(configuration: c)
    }()

    static func url(for title: String) -> URL {
        let path = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return URL(string: "https://en.wikipedia.org/wiki/" + path)!
    }

    // Searching is the fallback only when no guess exists: a search hit for a near-miss title is often unrelated
    // ("Swift version history" -> "Taylor Swift masters dispute").
    static func resolve(_ guesses: [String], fallback: String) async -> [String] {
        guard !guesses.isEmpty else { return await search(fallback).map { [$0] } ?? [] }
        let result = try? await query(["titles": guesses.joined(separator: "|"), "redirects": "1"])
        let pages = result?["pages"] as? [[String: Any]] ?? []
        let existing = Set(pages.filter { $0["missing"] == nil && $0["invalid"] == nil }.compactMap { $0["title"] as? String })
        // Titles are normalized first ("macOS" -> "MacOS"), then redirected.
        var renamed: [String: String] = [:]
        for key in ["normalized", "redirects"] {
            for rename in result?[key] as? [[String: Any]] ?? [] {
                if let from = rename["from"] as? String, let to = rename["to"] as? String { renamed[from] = to }
            }
        }
        var found: [String] = []
        for guess in guesses {
            let normalized = renamed[guess] ?? guess
            let title = renamed[normalized] ?? normalized
            if existing.contains(title), !found.contains(title) { found.append(title) }
        }
        if found.isEmpty, let hit = await search(guesses[0]) { found.append(hit) }
        return found
    }

    private static func search(_ text: String) async -> String? {
        let hits = (try? await query(["list": "search", "srsearch": text, "srlimit": "1"]))?["search"] as? [[String: Any]]
        return hits?.first?["title"] as? String
    }

    private static func query(_ params: [String: String]) async throws -> [String: Any]? {
        var components = URLComponents(url: api, resolvingAgainstBaseURL: false)!
        components.queryItems = (["action": "query", "format": "json", "formatversion": "2"].merging(params) { $1 })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, _) = try await session.data(from: components.url!)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["query"] as? [String: Any]
    }
}
