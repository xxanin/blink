public enum FuzzyMatcher {
    private static let exactScore = 1000.0
    private static let prefixScore = 900.0
    private static let scatteredCap = 800.0
    private static let scatteredScale = 12.0
    private static let lengthPenalty = 0.5

    private static let matchBonus = 1.0
    private static let firstCharBonus = 10.0
    private static let wordStartBonus = 8.0
    private static let camelHumpBonus = 6.0
    private static let consecutiveBonus = 5.0
    private static let wordSeparators: Set<Character> = [" ", "-", "_", ".", "(", "/"]

    public static func score(_ query: String, _ candidate: String) -> Double? {
        let lowerQuery = query.lowercased()
        let lowerCandidate = candidate.lowercased()
        if lowerQuery.isEmpty { return 0 }
        if lowerCandidate == lowerQuery { return exactScore }
        if lowerCandidate.hasPrefix(lowerQuery) { return prefixScore - Double(lowerCandidate.count - lowerQuery.count) }

        let q = Array(lowerQuery)
        let c = Array(lowerCandidate)
        let original = Array(candidate)
        guard q.count <= c.count else { return nil }
        let sameShape = original.count == c.count

        // Greedy from the first hit can miss the real word ("trans" -> the t in "https"), so try every start.
        var best: Double?
        for start in c.indices where c[start] == q[0] {
            guard let s = align(q, c, original, from: start, sameShape: sameShape) else { break }
            best = max(best ?? s, s)
        }
        guard let score = best else { return nil }
        return min(scatteredCap, score * scatteredScale - Double(c.count) * lengthPenalty)
    }

    private static func align(_ q: [Character], _ c: [Character], _ original: [Character], from start: Int, sameShape: Bool) -> Double? {
        var score = 0.0
        var matched = 0
        var previous = -2
        for i in start..<c.count where matched < q.count {
            guard c[i] == q[matched] else { continue }
            score += matchBonus + positionBonus(at: i, in: original, sameShape: sameShape)
            if previous == i - 1 { score += consecutiveBonus }
            previous = i
            matched += 1
        }
        return matched == q.count ? score : nil
    }

    private static func positionBonus(at i: Int, in original: [Character], sameShape: Bool) -> Double {
        if i == 0 { return firstCharBonus }
        guard sameShape else { return 0 }
        let before = original[i - 1]
        if wordSeparators.contains(before) { return wordStartBonus }
        if original[i].isUppercase && before.isLowercase { return camelHumpBonus }
        return 0
    }
}
