import Foundation

/// File names ("readme.md", "Safari.app") stay out: a bare domain needs a common TLD.
public enum WebAddress {
    static let commonTLDs: Set<String> = [
        "com", "org", "net", "io", "dev", "ai", "co", "me", "gg", "xyz", "edu", "gov", "info", "tv", "fm", "so",
        "to", "ly", "cc", "uk", "de", "ua", "pl", "eu", "fr", "nl", "es", "it", "ch", "se", "no", "fi", "dk",
        "cz", "at", "be", "jp", "us", "ca", "au", "in", "ru", "br", "cn", "kr", "page", "site", "blog", "wiki",
    ]

    private static let maxPortDigits = 5
    private static let maxIPv4Octet = 255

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
            guard (1...maxPortDigits).contains(port.count), port.allSatisfy(\.isASCII), port.allSatisfy(\.isNumber) else { return nil }
            host = String(host[..<colon])
            hasPort = true
        }
        let labels = host.lowercased().split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let local: Bool
        if host.lowercased() == "localhost" {
            local = true
        } else if isIPv4(labels) {
            // An IP alone could be a version number ("1.2.3.4"); it needs a port or a path.
            guard hasPort || hasPath else { return nil }
            local = true
        } else {
            guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
                  tld.allSatisfy({ $0.isASCII && $0.isLetter }),
                  labels.dropLast().allSatisfy(isHostnameLabel)
            else { return nil }
            guard commonTLDs.contains(tld) || hasPath || hasPort || labels.first == "www" else { return nil }
            local = false
        }
        return URL(string: (local ? "http://" : "https://") + s)
    }

    private static func isIPv4(_ labels: [String]) -> Bool {
        labels.count == 4 && labels.allSatisfy { label in
            !label.isEmpty && label.count <= 3 && label.allSatisfy(\.isASCII)
                && Int(label).map { $0 <= maxIPv4Octet } == true
        }
    }

    private static func isHostnameLabel(_ label: String) -> Bool {
        !label.isEmpty && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}
