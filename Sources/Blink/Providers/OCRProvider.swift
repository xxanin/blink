import AppKit
import BlinkCore
import Vision

/// "ocr", "text from image": reads the text in the image on the clipboard (a ⌃⇧⌘4 screenshot) with
/// Vision, on device. The text opens in the answer view; ↩ copies it.
final class OCRProvider: Provider {
    private static let keywords = ["ocr", "text from image", "copy text", "scan text", "extract text", "recognize text"]
    static var icon: NSImage { Icons.tile("text.viewfinder", .systemPurple) }

    func results(for query: String) -> [ResultItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let best = Self.keywords.compactMap({ FuzzyMatcher.score(q, $0) }).max() else { return [] }
        let score = q.lowercased() == "ocr" ? 10_000 : best * 0.9
        // Only the type list is checked here; the image is decoded on ↩.
        guard NSPasteboard.general.canReadItem(withDataConformingToTypes: [NSPasteboard.PasteboardType.png.rawValue,
                                                                          NSPasteboard.PasteboardType.tiff.rawValue]) else {
            return [ResultItem(title: "Copy Text from Image", subtitle: "No image on the clipboard — take one with ⌃⇧⌘4",
                               icon: .image(Self.icon), actionHint: "", score: score, perform: { _ in .refresh })]
        }
        return [ResultItem(
            title: "Copy Text from Image",
            subtitle: "Reads the image on the clipboard, on this Mac",
            icon: .image(Self.icon),
            actionHint: "Read · ⇧↩ Copy",
            score: score,
            id: "ocr",
            perform: { copyNow in
                guard let image = NSImage(pasteboard: .general)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { NSSound.beep(); return .refresh }
                if copyNow {
                    Task { if let text = await Self.recognize(image), !text.isEmpty { Pasteboard.copy(text) } }
                    return .hide
                }
                return .document(Self.document(image))
            }
        )]
    }

    static func document(_ image: CGImage) -> Document {
        Document(title: "Text from Image", icon: icon, loading: "Reading text…",
                 slowLoading: "First use: macOS is preparing text recognition for Blink (under a minute, only once)…") {
            let start = Date()
            let text = await recognize(image) ?? ""
            let seconds = String(format: "%.1f s", Date().timeIntervalSince(start))
            guard !text.isEmpty else {
                let msg = NSAttributedString(string: "No text found in the image.",
                                             attributes: [.font: AnswerView.bodyFont, .foregroundColor: NSColor.secondaryLabelColor])
                return .init(body: msg, copy: "", status: "Vision · \(seconds)")
            }
            let lines = text.split(separator: "\n").count
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            style.paragraphSpacing = 2
            let attrs: [NSAttributedString.Key: Any] = [.font: AnswerView.bodyFont, .foregroundColor: NSColor.labelColor,
                                                        .paragraphStyle: style]
            return .init(body: NSAttributedString(string: text, attributes: attrs), copy: text,
                         status: "Vision · \(lines) line\(lines == 1 ? "" : "s") · \(seconds) · \(image.width)×\(image.height)")
        }
    }

    /// Lines top to bottom; nil if Vision failed.
    static func recognize(_ image: CGImage) async -> String? {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                do {
                    try VNImageRequestHandler(cgImage: image).perform([request])
                    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    cont.resume(returning: lines.joined(separator: "\n"))
                } catch {
                    cont.resume(returning: nil)
                }
            }
        }
    }
}
