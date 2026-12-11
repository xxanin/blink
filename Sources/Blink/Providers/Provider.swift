import AppKit

struct ResultItem {
    enum Icon {
        case file(String)
        case image(NSImage)
    }

    enum Outcome {
        case hide
        case refresh
        case setQuery(String)
        case ai(AIRequest)
        case showAnswer(AnswerHistory.Entry)
        case script(Script)
        case document(Document)
    }

    static let topScore = 10_000.0

    var title: String
    var subtitle: String?
    var icon: Icon
    var actionHint: String
    var score: Double
    var prominent = false
    var id: String? = nil
    // `alternate` is Shift-Return: reveal in Finder, force quit, SIGKILL.
    var perform: (_ alternate: Bool) -> Outcome
}

struct Document {
    struct Content {
        var body: NSAttributedString
        var copy: String
        var status: String
    }

    var title: String
    var icon: NSImage
    var loading = ""
    var slowLoading: String? = nil
    var hint = "↩ Copy · ⎋ Back"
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
