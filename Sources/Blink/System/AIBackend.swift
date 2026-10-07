import Foundation

enum AIStatus { case unknown, available, unavailable }

struct AIStats {
    let seconds: Double
    let tokens: Int
}

/// A model server Blink can stream answers from: local llama.cpp server or the Google AI Studio API.
protocol AIBackend: AnyObject {
    var status: AIStatus { get }
    var model: String { get }
    var onStatusChange: (() -> Void)? { get set }
    /// Subtitle of the "? …" row while `status` is `.unavailable`.
    var unavailableHint: String { get }

    func refreshStatus()
    /// Gets the model (or connection) ready while the user is still typing.
    func warmUp()
    /// Streams a reply. `image` is JPEG data sent along with the prompt.
    /// Callbacks run on the main thread; nothing is called after cancellation.
    func chat(system: String, prompt: String, image: Data?, maxTokens: Int,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<AIStats, Error>) -> Void) -> Task<Void, Never>
}

extension AIBackend {
    func chat(system: String, prompt: String, maxTokens: Int,
              onText: @escaping (String) -> Void,
              completion: @escaping (Result<AIStats, Error>) -> Void) -> Task<Void, Never> {
        chat(system: system, prompt: prompt, image: nil, maxTokens: maxTokens, onText: onText, completion: completion)
    }
}

enum AI {
    enum Kind: String { case local, google }

    static var backend: AIBackend {
        Settings.aiBackend == .google ? Gemini.shared : LlamaServer.shared
    }
}
