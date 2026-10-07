import Foundation

/// What a script in ~/.config/blink/scripts says about itself in its leading comments:
///
///     #!/usr/bin/env bash
///     # blink: Watch movie
///     # keywords: anime show episode
///     # icon: play.rectangle.fill purple
///     # mode: output
///
/// Every line is optional; the title falls back to the file name ("select-movie.sh" → "Select movie").
public struct ScriptHeader: Equatable {
    public enum Mode: String {
        case silent // run in the background
        case output // show what it prints
    }

    public var title: String
    public var keywords: [String] = []
    public var symbol: String?
    public var color: String?
    public var mode: Mode = .silent

    static let maxLines = 20

    public static func parse(_ text: String, fileName: String) -> ScriptHeader {
        var header = ScriptHeader(title: defaultTitle(fileName))
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(maxLines) {
            guard let (key, value) = field(line) else { continue }
            switch key {
            case "blink": if !value.isEmpty { header.title = value }
            case "keywords":
                header.keywords = value.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
            case "icon":
                let parts = value.split(separator: " ").map(String.init)
                header.symbol = parts.first
                header.color = parts.count > 1 ? parts[1].lowercased() : nil
            case "mode": header.mode = Mode(rawValue: value.lowercased()) ?? .silent
            default: break
            }
        }
        return header
    }

    /// "# key: value", "// key: value" or "-- key: value" → (key, value).
    private static func field(_ line: Substring) -> (String, String)? {
        var s = line.trimmingCharacters(in: .whitespaces)
        guard !s.hasPrefix("#!") else { return nil }
        guard let prefix = ["#", "//", "--"].first(where: { s.hasPrefix($0) }) else { return nil }
        s.removeFirst(prefix.count)
        guard let colon = s.firstIndex(of: ":") else { return nil }
        let key = s[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.contains(" ") else { return nil }
        return (key, s[s.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    static func defaultTitle(_ fileName: String) -> String {
        let base = (fileName as NSString).deletingPathExtension
        let words = base.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}
