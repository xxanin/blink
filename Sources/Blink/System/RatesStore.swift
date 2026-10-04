import Foundation

/// Exchange rates (base USD) from open.er-api.com — free, no API key, ~160 currencies,
/// updated daily. Cached on disk so conversion works instantly and offline.
final class RatesStore {
    static let shared = RatesStore()

    private static let endpoint = URL(string: "https://open.er-api.com/v6/latest/USD")!
    private static let maxAge: TimeInterval = 6 * 3600

    private(set) var rates: [String: Double] = [:]
    private(set) var updated: Date?
    private var fetching = false

    var codes: Set<String> { Set(rates.keys) }

    private struct Response: Decodable {
        let result: String
        let time_last_update_unix: TimeInterval
        let rates: [String: Double]
    }

    private var cacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "app.blink.launcher")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("rates.json")
    }

    func loadCache() {
        guard let data = try? Data(contentsOf: cacheURL) else { return }
        apply(data)
    }

    func refreshIfStale() {
        let fetchedAt = (try? cacheURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let fetchedAt, Date().timeIntervalSince(fetchedAt) < Self.maxAge, !rates.isEmpty { return }
        fetch()
    }

    func convert(_ amount: Double, from: String, to: String) -> Double? {
        guard let f = rates[from], let t = rates[to], f > 0 else { return nil }
        return amount / f * t
    }

    private func fetch() {
        guard !fetching else { return }
        fetching = true
        var req = URLRequest(url: Self.endpoint, timeoutInterval: 15)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        URLSession.shared.dataTask(with: req) { [weak self] data, _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.fetching = false
                guard let data, self.apply(data) else { return }
                try? data.write(to: self.cacheURL, options: .atomic)
            }
        }.resume()
    }

    @discardableResult
    private func apply(_ data: Data) -> Bool {
        guard let r = try? JSONDecoder().decode(Response.self, from: data),
              r.result == "success", !r.rates.isEmpty else { return false }
        rates = r.rates
        updated = Date(timeIntervalSince1970: r.time_last_update_unix)
        return true
    }
}
