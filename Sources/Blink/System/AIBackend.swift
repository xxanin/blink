import Foundation

enum AIStatus { case unknown, available, unavailable }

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
              completion: @escaping (Result<Void, Error>) -> Void) -> Task<Void, Never>
}

enum AI {
    enum Kind: String { case local, google }

    static var backend: AIBackend {
        Settings.aiBackend == .google ? Gemini.shared : LlamaServer.shared
    }

    /// The server-sent-events loop both backends share. `texts` reads one `data:` event (throws to fail);
    /// `httpError` turns a non-200 reply body into the error; `onOpen` and `onFailure` run on the main thread.
    static func stream(_ request: URLRequest, session: URLSession,
                       httpError: @escaping (Data, Int) -> Error,
                       mapError: @escaping (Error) -> Error,
                       texts: @escaping ([String: Any]) throws -> [String],
                       onOpen: @escaping () -> Void = {},
                       onFailure: @escaping (Error) -> Void = { _ in },
                       onText: @escaping (String) -> Void,
                       completion: @escaping (Result<Void, Error>) -> Void) -> Task<Void, Never> {
        Task {
            do {
                let (bytes, resp) = try await session.bytes(for: request)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if code != 200 {
                    var body = Data()
                    for try await b in bytes { body.append(b) }
                    throw httpError(body, code)
                }
                await MainActor.run { onOpen() }
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if payload == "[DONE]" { break }
                    guard let obj = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any]
                    else { continue }
                    for text in try texts(obj) where !text.isEmpty {
                        await MainActor.run { if !Task.isCancelled { onText(text) } }
                    }
                }
                await MainActor.run { if !Task.isCancelled { completion(.success(())) } }
            } catch {
                if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                let mapped = mapError(error)
                await MainActor.run {
                    onFailure(mapped)
                    if !Task.isCancelled { completion(.failure(mapped)) }
                }
            }
        }
    }
}
