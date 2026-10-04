import Foundation

/// Parses "time in tokyo", "tokyo time", "15:00 nyc to warsaw", "3pm london", "9am in pst".
/// A query needs either the word "time"/"now" or an explicit clock time ("15:00", "3pm"),
/// so plain words like "tokyo" don't trigger it.
public struct TimeQuery {
    public struct Zone {
        public let tz: TimeZone
        public let name: String
    }

    public let date: Date
    public let from: Zone
    public let to: Zone
    /// False for "time in X" (current time), true for "15:00 X to Y".
    public let explicitTime: Bool

    /// "7 h ahead of Warsaw", "3.5 h behind New York", "same time as London".
    public var offsetDescription: String {
        let diff = Double(to.tz.secondsFromGMT(for: date) - from.tz.secondsFromGMT(for: date)) / 3600
        if diff == 0 { return "same time as \(from.name)" }
        let h = abs(diff) == abs(diff).rounded() ? String(Int(abs(diff))) : String(format: "%g", abs(diff))
        return "\(h) h \(diff > 0 ? "ahead of" : "behind") \(from.name)"
    }

    public static func parse(_ input: String, now: Date = Date(), local: TimeZone = .current) -> TimeQuery? {
        var s = input.lowercased().split(separator: " ").joined(separator: " ")
        guard !s.isEmpty else { return nil }

        var keyword = false
        for prefix in ["what time is it in ", "what time in ", "time in ", "now in ", "time at ", "time "]
        where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
            keyword = true
            break
        }
        if s.hasSuffix(" time") { s.removeLast(5); keyword = true }

        // Optional clock time at the start.
        var clock: (h: Int, m: Int)?
        let ns = s as NSString
        if let m = clockRegex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            var h = Int(group(1)!)!
            let minute = group(2).flatMap { Int($0) } ?? 0
            let ampm = group(3)
            guard group(2) != nil || ampm != nil else { return nil } // "5" alone isn't a time
            if let ampm {
                guard (1...12).contains(h) else { return nil }
                if ampm.hasPrefix("p"), h != 12 { h += 12 }
                if ampm.hasPrefix("a"), h == 12 { h = 0 }
            }
            guard h < 24, minute < 60 else { return nil }
            clock = (h, minute)
            s = ns.substring(from: m.range.upperBound).trimmingCharacters(in: .whitespaces)
        } else if s.hasPrefix("noon") || s.hasPrefix("midnight") {
            clock = s.hasPrefix("noon") ? (12, 0) : (0, 0)
            s = String(s.drop(while: { $0 != " " })).trimmingCharacters(in: .whitespaces)
        }

        // "<zoneA> to <zoneB>"; either side may be empty (= local).
        let words = s.split(separator: " ").map(String.init)
        let connectors: Set<String> = ["to", "in", "into", "=", "->", "=>", "at"]
        let left: String, right: String
        if let i = words.firstIndex(where: connectors.contains) {
            left = words[..<i].joined(separator: " ")
            right = words[(i + 1)...].joined(separator: " ")
        } else {
            left = s
            right = ""
        }

        let localZone = Zone(tz: local, name: cityName(local))
        func zone(_ phrase: String) -> Zone? {
            phrase.isEmpty ? localZone : resolve(phrase)
        }

        if let clock {
            guard !(left.isEmpty && right.isEmpty),
                  let from = zone(left), let to = zone(right) else { return nil }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = from.tz
            var c = cal.dateComponents([.year, .month, .day], from: now)
            c.hour = clock.h
            c.minute = clock.m
            guard let date = cal.date(from: c) else { return nil }
            return TimeQuery(date: date, from: from, to: to, explicitTime: true)
        }

        guard keyword else { return nil }
        let target = right.isEmpty ? left : right
        guard !target.isEmpty, let to = resolve(target) else { return nil }
        return TimeQuery(date: now, from: localZone, to: to, explicitTime: false)
    }

    // MARK: - Zones

    private static let clockRegex = try! NSRegularExpression(
        pattern: #"^(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|a|p)?(?=\s|$)"#)

    static func resolve(_ phrase: String) -> Zone? {
        guard let tz = zones[phrase] else { return nil }
        let name: String
        if phrase.count <= 3 || abbreviations.contains(phrase) {
            name = abbreviations.contains(phrase) ? phrase.uppercased() : cityName(tz)
        } else {
            name = phrase.capitalized
        }
        return Zone(tz: tz, name: name)
    }

    static func cityName(_ tz: TimeZone) -> String {
        let city = tz.identifier.split(separator: "/").last.map(String.init) ?? tz.identifier
        return city.replacingOccurrences(of: "_", with: " ")
    }

    private static let abbreviations: Set<String> =
        Set(TimeZone.abbreviationDictionary.keys.map { $0.lowercased() }).union(["utc", "gmt"])

    private static let aliases: [String: String] = [
        "nyc": "America/New_York", "ny": "America/New_York", "new york city": "America/New_York",
        "boston": "America/New_York", "washington": "America/New_York", "dc": "America/New_York",
        "miami": "America/New_York", "atlanta": "America/New_York", "et": "America/New_York",
        "eastern": "America/New_York", "montreal": "America/Toronto",
        "dallas": "America/Chicago", "houston": "America/Chicago", "austin": "America/Chicago",
        "ct": "America/Chicago", "central": "America/Chicago",
        "mountain": "America/Denver", "mt": "America/Denver",
        "la": "America/Los_Angeles", "sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "las vegas": "America/Los_Angeles", "cupertino": "America/Los_Angeles",
        "silicon valley": "America/Los_Angeles", "pt": "America/Los_Angeles", "pacific": "America/Los_Angeles",
        "rio": "America/Sao_Paulo", "brazil": "America/Sao_Paulo", "argentina": "America/Argentina/Buenos_Aires",
        "uk": "Europe/London", "england": "Europe/London", "britain": "Europe/London",
        "germany": "Europe/Berlin", "munich": "Europe/Berlin", "frankfurt": "Europe/Berlin", "hamburg": "Europe/Berlin",
        "france": "Europe/Paris", "spain": "Europe/Madrid", "barcelona": "Europe/Madrid",
        "italy": "Europe/Rome", "milan": "Europe/Rome", "netherlands": "Europe/Amsterdam",
        "poland": "Europe/Warsaw", "krakow": "Europe/Warsaw", "wroclaw": "Europe/Warsaw", "gdansk": "Europe/Warsaw",
        "ukraine": "Europe/Kyiv", "kyiv": "Europe/Kyiv", "kiev": "Europe/Kyiv",
        "russia": "Europe/Moscow", "st petersburg": "Europe/Moscow", "saint petersburg": "Europe/Moscow",
        "turkey": "Europe/Istanbul", "israel": "Asia/Jerusalem", "tel aviv": "Asia/Jerusalem",
        "uae": "Asia/Dubai", "abu dhabi": "Asia/Dubai", "kazakhstan": "Asia/Almaty", "astana": "Asia/Almaty",
        "india": "Asia/Kolkata", "delhi": "Asia/Kolkata", "new delhi": "Asia/Kolkata",
        "mumbai": "Asia/Kolkata", "bangalore": "Asia/Kolkata", "bengaluru": "Asia/Kolkata",
        "thailand": "Asia/Bangkok", "vietnam": "Asia/Ho_Chi_Minh", "china": "Asia/Shanghai",
        "beijing": "Asia/Shanghai", "shenzhen": "Asia/Shanghai", "korea": "Asia/Seoul",
        "japan": "Asia/Tokyo", "osaka": "Asia/Tokyo", "kyoto": "Asia/Tokyo",
        "utc": "UTC", "gmt": "GMT", "zulu": "UTC",
    ]

    private static let zones: [String: TimeZone] = {
        var map: [String: TimeZone] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers {
            guard let tz = TimeZone(identifier: id), let last = id.split(separator: "/").last else { continue }
            let city = last.replacingOccurrences(of: "_", with: " ").lowercased()
            if map[city] == nil { map[city] = tz }
        }
        for (abbr, id) in TimeZone.abbreviationDictionary {
            if let tz = TimeZone(identifier: id) { map[abbr.lowercased()] = tz }
        }
        for (alias, id) in aliases {
            // Older tz databases spell Kyiv as Kiev.
            if let tz = TimeZone(identifier: id) ?? (id == "Europe/Kyiv" ? TimeZone(identifier: "Europe/Kiev") : nil) {
                map[alias] = tz
            }
        }
        return map
    }()
}
