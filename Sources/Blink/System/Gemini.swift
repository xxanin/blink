import Foundation

/// Google AI Studio (Gemini API) client: streaming generateContent over SSE.
final class Gemini: AIBackend {
    static let shared = Gemini()

    /// Models offered in Settings — both accept thinkingLevel "minimal", which keeps replies instant.
    static let models = ["gemini-3.5-flash-lite", "gemma-4-26b-a4b-it"]

    enum Failure: LocalizedError {
        case noKey, offline, timedOut, server(String)

        var errorDescription: String? {
            switch self {
            case .noKey: return "Add a Google AI Studio API key in Settings (⌘,). Get one at aistudio.google.com/apikey."
            case .offline: return "Can't reach the Google AI API. Check your internet connection."
            case .timedOut: return "The Google AI API didn't respond in time."
            case .server(let m): return m
            }
        }
    }

    private(set) var status: AIStatus = .unknown {
        didSet { if status != oldValue { onStatusChange?() } }
    }
    var onStatusChange: (() -> Void)?

    var model: String { Settings.googleModel }
    var unavailableHint: String { "Add a Google AI Studio API key in Settings (⌘,)" }

    private let base = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/")!
    private var lastWarmUp = Date.distantPast

    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60 // image requests sometimes queue for 20–35 s on the free tier
        c.timeoutIntervalForResource = 300
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.waitsForConnectivity = false
        return URLSession(configuration: c)
    }()

    func refreshStatus() {
        status = Settings.googleAPIKey.isEmpty ? .unavailable : .available
    }

    /// Opens the TLS connection ahead of time, so ↩ only pays for generation. Throttled to once per 30 s.
    func warmUp() {
        let key = Settings.googleAPIKey
        guard !key.isEmpty, Date().timeIntervalSince(lastWarmUp) > 30 else { return }
        lastWarmUp = Date()
        var req = URLRequest(url: base.appendingPathComponent(model), timeoutInterval: 5)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        session.dataTask(with: req).resume()
    }

    /// Gemini models can fetch web pages themselves (url_context tool); Gemma on AI Studio can't.
    var canReadURLs: Bool { !model.hasPrefix("gemma") }

    func chat(system: String, prompt: String, image: Data?, maxTokens: Int,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<AIStats, Error>) -> Void) -> Task<Void, Never> {
        chat(system: system, prompt: prompt, image: image, maxTokens: maxTokens, readURLs: false,
             onText: onText, completion: completion)
    }

    /// `readURLs`: let the model fetch the pages linked in the prompt.
    func chat(system: String, prompt: String, image: Data? = nil, maxTokens: Int, readURLs: Bool,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<AIStats, Error>) -> Void) -> Task<Void, Never> {
        let key = Settings.googleAPIKey
        let model = model
        var body: [String: Any] = [
            "generationConfig": [
                "temperature": 0.3,
                "maxOutputTokens": maxTokens,
                "thinkingConfig": ["thinkingLevel": "minimal"],
            ],
        ]
        if readURLs { body["tools"] = [["url_context": [String: Any]()]] }
        var parts: [[String: Any]] = []
        if let image { parts.append(["inline_data": ["mime_type": "image/jpeg", "data": image.base64EncodedString()]]) }
        // Gemma on AI Studio has no system role — prepend the instructions instead.
        if model.hasPrefix("gemma") {
            parts.append(["text": system + "\n\n" + prompt])
        } else {
            body["systemInstruction"] = ["parts": [["text": system]]]
            parts.append(["text": prompt])
        }
        body["contents"] = [["role": "user", "parts": parts]]
        var url = URLComponents(url: base.appendingPathComponent("\(model):streamGenerateContent"),
                                resolvingAgainstBaseURL: false)!
        url.queryItems = [URLQueryItem(name: "alt", value: "sse")]
        var req = URLRequest(url: url.url!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let start = Date()
        return Task { [session] in
            do {
                if key.isEmpty { throw Failure.noKey }
                let (bytes, resp) = try await session.bytes(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code != 200 {
                    var data = Data()
                    for try await b in bytes { data.append(b) }
                    throw Failure.server(Gemini.errorMessage(data, code: code))
                }
                var tokens = 0
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard line.hasPrefix("data:"),
                          let obj = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
                    else { continue }
                    if let err = obj["error"] as? [String: Any] {
                        throw Failure.server(err["message"] as? String ?? "The Google AI API returned an error.")
                    }
                    let parts = ((obj["candidates"] as? [[String: Any]])?.first?["content"] as? [String: Any])?["parts"]
                        as? [[String: Any]] ?? []
                    for part in parts where part["thought"] as? Bool != true {
                        if let text = part["text"] as? String, !text.isEmpty {
                            await MainActor.run { if !Task.isCancelled { onText(text) } }
                        }
                    }
                    if let n = (obj["usageMetadata"] as? [String: Any])?["candidatesTokenCount"] as? Int { tokens = n }
                }
                let stats = AIStats(seconds: Date().timeIntervalSince(start), tokens: tokens)
                await MainActor.run { if !Task.isCancelled { completion(.success(stats)) } }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                let mapped = Gemini.map(error)
                await MainActor.run { if !Task.isCancelled { completion(.failure(mapped)) } }
            }
        }
    }

    private static func errorMessage(_ data: Data, code: Int) -> String {
        let err = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
        let msg = err?["message"] as? String ?? "The Google AI API returned HTTP \(code)."
        switch err?["status"] as? String {
        case "INVALID_ARGUMENT" where msg.localizedCaseInsensitiveContains("API key"),
             "PERMISSION_DENIED", "UNAUTHENTICATED":
            return "The Google AI Studio API key was rejected. Check it in Settings (⌘,)."
        case "NOT_FOUND":
            return "Google AI has no model \(Settings.googleModel). Pick another one in Settings (⌘,)."
        case "RESOURCE_EXHAUSTED":
            return "Google AI rate limit reached. Wait a minute, or switch to the local model in Settings."
        default:
            return msg
        }
    }

    private static func map(_ error: Error) -> Error {
        guard let u = error as? URLError else { return error }
        switch u.code {
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .notConnectedToInternet, .dnsLookupFailed:
            return Failure.offline
        case .timedOut:
            return Failure.timedOut
        default:
            return error
        }
    }
}
