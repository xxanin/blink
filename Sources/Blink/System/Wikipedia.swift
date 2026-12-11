import Foundation

/// Just enough of the Wikipedia API to back up AI answers that need current information.
enum Wikipedia {
    private static let api = URL(string: "https://en.wikipedia.org/w/api.php")!

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        // Wikimedia asks API clients to identify themselves.
        c.httpAdditionalHeaders = ["User-Agent": "Blink/1.0 (personal macOS launcher)"]
        return URLSession(configuration: c)
    }()

    static func url(for title: String) -> URL {
        let path = title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return URL(string: "https://en.wikipedia.org/wiki/" + path)!
    }

    /// Turns the model's title guesses into real article titles (following redirects). Searching is the fallback
    /// only when none of them exists — a search hit for a near-miss title is often unrelated
    /// ("Swift version history" → "Taylor Swift masters dispute"). With no guesses, searches for `fallback`.
    static func resolve(_ guesses: [String], fallback: String) async -> [String] {
        guard !guesses.isEmpty else { return await search(fallback).map { [$0] } ?? [] }
        let result = try? await query(["titles": guesses.joined(separator: "|"), "redirects": "1"])
        let pages = result?["pages"] as? [[String: Any]] ?? []
        let existing = Set(pages.filter { $0["missing"] == nil && $0["invalid"] == nil }.compactMap { $0["title"] as? String })
        // "macOS" → "MacOS" (normalized) → … (redirect)
        var renamed: [String: String] = [:]
        for key in ["normalized", "redirects"] {
            for r in result?[key] as? [[String: Any]] ?? [] {
                if let from = r["from"] as? String, let to = r["to"] as? String { renamed[from] = to }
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
        var c = URLComponents(url: api, resolvingAgainstBaseURL: false)!
        c.queryItems = (["action": "query", "format": "json", "formatversion": "2"].merging(params) { $1 })
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        let (data, _) = try await session.data(from: c.url!)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["query"] as? [String: Any]
    }
}
