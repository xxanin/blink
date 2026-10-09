import Foundation

/// Remembers which result you picked for what you typed, so it ranks higher the next time you type that,
/// or any shorter start of it: pick Telegram from "tel" and "t" and "te" lead to it too.
/// Picks fade with a two-week half-life, so old habits give way to new ones. Kept in Application Support.
final class PickHistory {
    static let shared = PickHistory()

    private struct Pick: Codable {
        var count: Double
        var last: Date
    }

    /// Typed query (lowercased, every prefix of it) → result id → pick.
    private var picks: [String: [String: Pick]] = [:]
    private static let maxPrefix = 12
    private static let maxQueries = 400
    private static let halfLifeDays = 14.0
    /// Enough to reorder close matches ("te": Terminal vs Telegram), not to beat a clearly better one.
    private static let maxBonus = 300.0

    private let file: URL? = CommandLine.arguments.contains("--selftest")
        ? nil
        : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Blink/picks.json")
    private let queue = DispatchQueue(label: "blink.picks", qos: .utility)

    private init() {
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        picks = (try? decoder.decode([String: [String: Pick]].self, from: data)) ?? [:]
    }

    func record(_ query: String, id: String) {
        let q = Self.normalize(query)
        guard !q.isEmpty else { return }
        let now = Date()
        for n in 1...min(q.count, Self.maxPrefix) {
            let key = String(q.prefix(n))
            var pick = picks[key]?[id] ?? Pick(count: 0, last: now)
            pick.count = decayed(pick, at: now) + 1
            pick.last = now
            picks[key, default: [:]][id] = pick
        }
        prune()
        save()
    }

    func bonus(_ query: String, id: String) -> Double {
        guard let pick = picks[Self.normalize(query)]?[id] else { return 0 }
        let strength = decayed(pick, at: Date())
        return Self.maxBonus * min(1, log2(1 + strength) / 3)
    }

    private func decayed(_ pick: Pick, at date: Date) -> Double {
        let days = date.timeIntervalSince(pick.last) / 86400
        return pick.count * pow(0.5, days / Self.halfLifeDays)
    }

    private static func normalize(_ query: String) -> String {
        query.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// Keeps the queries with the most recent picks.
    private func prune() {
        guard picks.count > Self.maxQueries else { return }
        let ranked = picks.map { ($0.key, $0.value.values.map(\.last).max() ?? .distantPast) }
            .sorted { $0.1 > $1.1 }
        for (key, _) in ranked.dropFirst(Self.maxQueries) { picks[key] = nil }
    }

    private func save() {
        guard let file else { return }
        let snapshot = picks
        queue.async {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            guard let data = try? encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}
