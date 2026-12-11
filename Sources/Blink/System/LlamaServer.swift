import Foundation

/// Minimal client for a local llama.cpp `llama-server` in router mode: health check, warm-up and streaming chat
/// over its OpenAI-compatible API.
final class LlamaServer: AIBackend {
    static let shared = LlamaServer()

    enum Failure: LocalizedError {
        case notRunning, timedOut, server(String)

        var errorDescription: String? {
            switch self {
            case .notRunning: return "llama-server isn't running. Start it with `llama-server`."
            case .timedOut: return "llama-server didn't respond in time."
            case .server(let m): return m
            }
        }
    }

    private(set) var status: AIStatus = .unknown {
        didSet { if status != oldValue { onStatusChange?() } }
    }
    var onStatusChange: (() -> Void)?

    var model: String { Settings.aiModel }
    var unavailableHint: String { "llama-server isn't running — ↩ to retry" }
    private var lastWarmUp = Date.distantPast

    private var base: URL {
        URL(string: Settings.llamaHost) ?? URL(string: "http://127.0.0.1:8080")!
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
        let req = URLRequest(url: base.appendingPathComponent("health"), timeoutInterval: 1)
        session.dataTask(with: req) { [weak self] _, resp, _ in
            let ok = (resp as? HTTPURLResponse)?.statusCode == 200
            DispatchQueue.main.async { self?.status = ok ? .available : .unavailable }
        }.resume()
    }

    /// Gets the model loaded now, so it's ready by the time the user presses ↩. A one-token request rather than
    /// `/models/load`, which refuses a model that's already running and doesn't wake a sleeping one.
    /// Cheap if already loaded; throttled to once per 30 s.
    func warmUp() {
        guard status != .unavailable, Date().timeIntervalSince(lastWarmUp) > 30 else { return }
        lastWarmUp = Date()
        let req = jsonRequest("v1/chat/completions", [
            "model": model,
            "messages": [["role": "user", "content": "hi"]],
            "max_tokens": 1,
            "reasoning_effort": "none",
        ])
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

    /// Debug (--selftest): unloads the model so the next request starts cold.
    func unload(completion: @escaping () -> Void) {
        session.dataTask(with: jsonRequest("models/unload", ["model": model])) { _, _, _ in completion() }.resume()
    }

    func listModels(_ completion: @escaping ([String]) -> Void) {
        let req = URLRequest(url: base.appendingPathComponent("v1/models"), timeoutInterval: 2)
        session.dataTask(with: req) { data, _, _ in
            let names = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["data"]
                .flatMap { $0 as? [[String: Any]] }?
                .compactMap { $0["id"] as? String } ?? []
            DispatchQueue.main.async { completion(names.sorted()) }
        }.resume()
    }

    // MARK: - Chat

    func chat(system: String, prompt: String, image: Data?, maxTokens: Int,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<Void, Error>) -> Void) -> Task<Void, Never> {
        var content: Any = prompt
        if let image {
            content = [
                ["type": "text", "text": prompt],
                ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + image.base64EncodedString()]],
            ]
        }
        let req = jsonRequest("v1/chat/completions", [
            "model": model,
            "stream": true,
            "reasoning_effort": "none",
            "messages": [["role": "system", "content": system], ["role": "user", "content": content]],
            "temperature": 0.3,
            "max_tokens": maxTokens,
        ])
        // App-lifetime singleton: capturing self strongly is fine.
        return AI.stream(req, session: session,
                         httpError: { body, code in
                             Failure.server(LlamaServer.errorMessage(body) ?? "llama-server returned HTTP \(code).")
                         },
                         mapError: LlamaServer.map,
                         texts: { obj in
                             if let err = obj["error"] as? [String: Any] {
                                 throw Failure.server(err["message"] as? String ?? "llama-server error")
                             }
                             let delta = (obj["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]
                             return (delta?["content"] as? String).map { [$0] } ?? []
                         },
                         onOpen: { self.status = .available },
                         onFailure: { if case Failure.notRunning = $0 { self.status = .unavailable } },
                         onText: onText, completion: completion)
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
              let err = obj["error"] as? [String: Any],
              let msg = err["message"] as? String else { return nil }
        if msg.contains("not found") {
            return "\(msg). Add it to ~/.config/llama.cpp/models.ini or pick another model in Settings."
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
