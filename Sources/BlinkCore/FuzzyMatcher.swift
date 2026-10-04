/// Subsequence matcher tuned for short names (apps, processes).
/// Scores: exact > prefix > word-start/acronym matches > scattered matches.
public enum FuzzyMatcher {
    public static func score(_ query: String, _ candidate: String) -> Double? {
        let qs = query.lowercased()
        let cs = candidate.lowercased()
        if qs.isEmpty { return 0 }
        if cs == qs { return 1000 }
        if cs.hasPrefix(qs) { return 900 - Double(cs.count - qs.count) }

        let q = Array(qs)
        let c = Array(cs)
        let orig = Array(candidate)
        guard q.count <= c.count else { return nil }
        let sameShape = orig.count == c.count

        var score = 0.0
        var qi = 0
        var prev = -2
        for i in 0..<c.count where qi < q.count {
            guard c[i] == q[qi] else { continue }
            var s = 1.0
            if i == 0 {
                s += 10
            } else if sameShape {
                let p = orig[i - 1]
                if p == " " || p == "-" || p == "_" || p == "." || p == "(" {
                    s += 8 // start of word
                } else if orig[i].isUppercase && p.isLowercase {
                    s += 6 // camelCase hump
                }
            }
            if prev == i - 1 { s += 5 } // consecutive run
            score += s
            prev = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        // Normalize so long names with a lucky scatter don't win, cap below prefix tier.
        return min(800, score * 12 - Double(c.count) * 0.5)
    }
}
