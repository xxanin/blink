import Foundation

final class PickHistory {
    static let shared = PickHistory()

    private struct Pick: Codable {
        var count: Double
        var last: Date
    }

    // Every prefix of the typed query, so a pick from "tel" also ranks for "t" and "te".
    private var picks: [String: [String: Pick]] = [:]
    private static let maxPrefix = 12
    private static let maxQueries = 400
    private static let halfLifeDays = 14.0
    // Enough to reorder close matches ("te": Terminal vs Telegram), not to beat a clearly better one.
    private static let maxBonus = 300.0
    private static let picksForFullBonus = 3.0
    private static let secondsPerDay = 86_400.0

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
        let normalized = Self.normalize(query)
        guard !normalized.isEmpty else { return }
        let now = Date()
        for length in 1...min(normalized.count, Self.maxPrefix) {
            let key = String(normalized.prefix(length))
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
        return Self.maxBonus * min(1, log2(1 + strength) / Self.picksForFullBonus)
    }

    private func decayed(_ pick: Pick, at date: Date) -> Double {
        let days = date.timeIntervalSince(pick.last) / Self.secondsPerDay
        return pick.count * pow(0.5, days / Self.halfLifeDays)
    }

    private static func normalize(_ query: String) -> String {
        query.lowercased().trimmingCharacters(in: .whitespaces)
    }

    private func prune() {
        guard picks.count > Self.maxQueries else { return }
        let lastPick = picks.mapValues { $0.values.map(\.last).max() ?? .distantPast }
        let byRecency = lastPick.keys.sorted { lastPick[$0]! > lastPick[$1]! }
        for key in byRecency.dropFirst(Self.maxQueries) { picks[key] = nil }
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
