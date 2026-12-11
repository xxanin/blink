import AppKit

struct ResultItem {
    enum Icon {
        case file(String)   // icon of a file/app at path (lazy, cached)
        case image(NSImage)
    }

    enum Outcome {
        case hide
        case refresh           // keep panel open, re-run the current query
        case setQuery(String)
        case ai(AIRequest)     // stream a model reply into the panel
        case showAnswer(AnswerHistory.Entry) // reopen an earlier answer
        case script(Script)    // run a script from ~/.config/blink/scripts
        case document(Document) // read-only text in the answer view (dictionary entry, OCR)
    }

    var title: String
    var subtitle: String?
    var icon: Icon
    /// Hint shown on the selected row, e.g. "Open", "Copy".
    var actionHint: String
    var score: Double
    /// Larger title — used for calculator/currency answers.
    var prominent = false
    /// Stable identity (app or file path, command title) so picks can be remembered (PickHistory).
    var id: String? = nil
    /// `alternate` is true when ⇧ is held: reveal in Finder, force quit, SIGKILL.
    var perform: (_ alternate: Bool) -> Outcome
}

/// Text to read in the answer view. `load` may be slow (OCR); the view shows a spinner until it returns.
struct Document {
    struct Content {
        var body: NSAttributedString
        /// What ↩ copies; empty when there's nothing to copy (a failure).
        var copy: String
        var status: String
    }

    var title: String
    var icon: NSImage
    var loading = ""
    /// Shown instead of `loading` once loading has taken a few seconds.
    var slowLoading: String? = nil
    /// Footer hints once loaded, e.g. "↩ Copy · ⇧↩ Dictionary · ⎋ Back".
    var hint = "↩ Copy · ⎋ Back"
    /// ⇧↩, if the document has a second action.
    var alternate: (() -> Void)? = nil
    var load: @MainActor () async -> Content
}

protocol Provider: AnyObject {
    func results(for query: String) -> [ResultItem]
    func panelWillShow()
    func panelDidHide()
}

extension Provider {
    func panelWillShow() {}
    func panelDidHide() {}
}

enum Pasteboard {
    static func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
