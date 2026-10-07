import Foundation

/// Recent "?" answers (↑ in an empty search field), kept in Application Support.
/// Transforms aren't stored — they're usually someone's private text.
final class AnswerHistory {
    static let shared = AnswerHistory()

    struct Entry: Codable {
        let question: String
        let answer: String
        let model: String
        let seconds: Double
        let sources: [String]
        let date: Date
    }

    private static let limit = 50
    private(set) var entries: [Entry] = [] // newest first

    private let file: URL? = CommandLine.arguments.contains("--selftest")
        ? FileManager.default.temporaryDirectory.appendingPathComponent("blink-selftest-history.json")
        : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Blink/history.json")

    private init() {
        guard let file, let data = try? Data(contentsOf: file) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        entries = (try? decoder.decode([Entry].self, from: data)) ?? []
    }

    func add(_ entry: Entry) {
        // Asking the same thing again replaces the older answer.
        entries.removeAll { $0.question.caseInsensitiveCompare(entry.question) == .orderedSame }
        entries.insert(entry, at: 0)
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    private func save() {
        guard let file else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(entries) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}
