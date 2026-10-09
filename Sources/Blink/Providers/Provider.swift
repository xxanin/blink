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
