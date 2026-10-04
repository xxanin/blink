import Foundation

/// Minimal client for a local Ollama server: health check, warm-up and streaming chat.
final class Ollama {
    static let shared = Ollama()

    enum Status { case unknown, available, unavailable }

    struct Stats {
        let seconds: Double
        let tokens: Int
    }

    enum Failure: LocalizedError {
        case notRunning, timedOut, server(String)

        var errorDescription: String? {
            switch self {
            case .notRunning: return "Ollama isn't running. Start it with `brew services start ollama` (or `ollama serve`)."
            case .timedOut: return "Ollama didn't respond in time."
            case .server(let m): return m
            }
        }
    }

    /// Sent identically by warm-up and real requests — a different num_ctx makes Ollama reload the model.
    static let contextLength = 8192

    private(set) var status: Status = .unknown {
        didSet { if status != oldValue { onStatusChange?() } }
    }
    var onStatusChange: (() -> Void)?

    var model: String { Settings.aiModel }
    private var lastWarmUp = Date.distantPast

    private var base: URL {
        URL(string: Settings.ollamaHost) ?? URL(string: "http://127.0.0.1:11434")!
    }

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 120  // max gap between chunks; covers a cold model load
        c.timeoutIntervalForResource = 600
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    // MARK: - Status & warm-up

    func refreshStatus() {
        let req = URLRequest(url: base.appendingPathComponent("api/version"), timeoutInterval: 1)
        session.dataTask(with: req) { [weak self] _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { self?.status = ok ? .available : .unavailable }
        }.resume()
    }

    /// Asks Ollama to load the model now, so it's ready by the time the user presses ↩.
    /// Cheap if already loaded (it just extends keep-alive); throttled to once per 30 s.
    func warmUp() {
        guard status != .unavailable, Date().timeIntervalSince(lastWarmUp) > 30 else { return }
        lastWarmUp = Date()
        let req = jsonRequest("api/generate", ["model": model, "options": ["num_ctx": Self.contextLength]])
        session.dataTask(with: req) { [weak self] _, resp, error in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async {
                guard let self else { return }
                if error != nil { self.status = .unavailable }
                if !ok { self.lastWarmUp = .distantPast } // retry next time
            }
        }.resume()
    }

    /// Debug (--selftest): allow an immediate warm-up again.
    func resetWarmUpThrottle() { lastWarmUp = .distantPast }

    func listModels(_ completion: @escaping ([String]) -> Void) {
        let req = URLRequest(url: base.appendingPathComponent("api/tags"), timeoutInterval: 2)
        session.dataTask(with: req) { data, _, _ in
            let names = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["models"]
                .flatMap { $0 as? [[String: Any]] }?
                .compactMap { $0["name"] as? String } ?? []
            DispatchQueue.main.async { completion(names.sorted()) }
        }.resume()
    }

    // MARK: - Chat

    /// Streams a reply. Callbacks run on the main thread; nothing is called after cancellation.
    func chat(system: String, prompt: String, maxTokens: Int,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<Stats, Error>) -> Void) -> Task<Void, Never> {
        let req = jsonRequest("api/chat", [
            "model": model,
            "stream": true,
            "think": false,
            "messages": [["role": "system", "content": system], ["role": "user", "content": prompt]],
            "options": ["num_ctx": Self.contextLength, "temperature": 0.3, "num_predict": maxTokens],
        ])
        let start = Date()
        return Task { [session, self] in // app-lifetime singleton: strong capture is fine
            do {
                let (bytes, resp) = try await session.bytes(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code != 200 {
                    var body = Data()
                    for try await b in bytes { body.append(b) }
                    throw Failure.server(Ollama.errorMessage(body) ?? "Ollama returned HTTP \(code).")
                }
                await MainActor.run { self.status = .available }
                var tokens = 0
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
                    else { continue }
                    if let err = obj["error"] as? String { throw Failure.server(err) }
                    if let msg = obj["message"] as? [String: Any], let text = msg["content"] as? String, !text.isEmpty {
                        await MainActor.run { if !Task.isCancelled { onText(text) } }
                    }
                    if obj["done"] as? Bool == true {
                        tokens = obj["eval_count"] as? Int ?? 0
                        break
                    }
                }
                let stats = Stats(seconds: Date().timeIntervalSince(start), tokens: tokens)
                await MainActor.run { if !Task.isCancelled { completion(.success(stats)) } }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                let mapped = Ollama.map(error)
                await MainActor.run {
                    if case Failure.notRunning = mapped { self.status = .unavailable }
                    if !Task.isCancelled { completion(.failure(mapped)) }
                }
            }
        }
    }

    // MARK: - Helpers

    private func jsonRequest(_ path: String, _ body: [String: Any]) -> URLRequest {
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return req
    }

    private static func errorMessage(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let msg = obj["error"] as? String else { return nil }
        if msg.contains("not found") {
            return "\(msg). Download it with `ollama pull \(Settings.aiModel)` or pick another model in Settings."
        }
        return msg
    }

    private static func map(_ error: Error) -> Error {
        guard let u = error as? URLError else { return error }
        switch u.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet:
            return Failure.notRunning
        case .timedOut:
            return Failure.timedOut
        default:
            return error
        }
    }
}
