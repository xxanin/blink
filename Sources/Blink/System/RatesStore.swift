import Foundation

final class RatesStore {
    static let shared = RatesStore()

    private static let endpoint = URL(string: "https://open.er-api.com/v6/latest/USD")!
    private static let maxAge: TimeInterval = 6 * 3600
    private static let requestTimeout: TimeInterval = 15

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
            .appendingPathComponent(Bundle.main.bundleIdentifier ?? "io.github.xxanin.blink")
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
        guard let fromRate = rates[from], let toRate = rates[to], fromRate > 0 else { return nil }
        return amount / fromRate * toRate
    }

    private func fetch() {
        guard !fetching else { return }
        fetching = true
        var req = URLRequest(url: Self.endpoint, timeoutInterval: Self.requestTimeout)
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
        guard let response = try? JSONDecoder().decode(Response.self, from: data),
              response.result == "success", !response.rates.isEmpty else { return false }
        rates = response.rates
        updated = Date(timeIntervalSince1970: response.time_last_update_unix)
        return true
    }
}
