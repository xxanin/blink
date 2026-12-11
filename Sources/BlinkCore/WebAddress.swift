import Foundation

/// A typed web address: "github.com/x", "https://…", "localhost:3000", "192.168.1.1".
/// File names ("readme.md", "Safari.app") stay out: a bare domain needs a common TLD.
public enum WebAddress {
    static let commonTLDs: Set<String> = [
        "com", "org", "net", "io", "dev", "ai", "co", "me", "gg", "xyz", "edu", "gov", "info", "tv", "fm", "so",
        "to", "ly", "cc", "uk", "de", "ua", "pl", "eu", "fr", "nl", "es", "it", "ch", "se", "no", "fi", "dk",
        "cz", "at", "be", "jp", "us", "ca", "au", "in", "ru", "br", "cn", "kr", "page", "site", "blog", "wiki",
    ]

    public static func url(from text: String) -> URL? {
        let s = text.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !s.contains(where: \.isWhitespace) else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let url = URL(string: s), url.host?.isEmpty == false else { return nil }
            return url
        }
        guard !lower.contains("://"), !lower.contains("@") else { return nil }
        let end = s.firstIndex(where: { "/?#".contains($0) }) ?? s.endIndex
        let hasPath = end != s.endIndex
        var host = String(s[..<end])
        var hasPort = false
        if let colon = host.firstIndex(of: ":") {
            let port = host[host.index(after: colon)...]
            guard (1...5).contains(port.count), port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber) else { return nil }
            host = String(host[..<colon])
            hasPort = true
        }
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let local: Bool
        if host.lowercased() == "localhost" {
            local = true
        } else if labels.count == 4, labels.allSatisfy({ !$0.isEmpty && $0.count <= 3 && $0.allSatisfy(\.isASCII)
                                                             && Int($0).map { $0 <= 255 } == true }) {
            // An IP alone could be a version number ("1.2.3.4"); it needs a port or a path.
            guard hasPort || hasPath else { return nil }
            local = true
        } else {
            guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
                  tld.allSatisfy({ $0.isASCII && $0.isLetter }),
                  labels.dropLast().allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } })
            else { return nil }
            guard commonTLDs.contains(tld) || hasPath || hasPort || labels.first == "www" else { return nil }
            local = false
        }
        return URL(string: (local ? "http://" : "https://") + s)
    }
}
