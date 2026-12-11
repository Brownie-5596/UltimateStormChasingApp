import Foundation

/// A U.S. county or county-equivalent (parish, borough, census area, independent city, municipio).
public struct County: Hashable, Sendable, Identifiable, Codable {
    /// Five-digit FIPS code, e.g. "40027".
    public var fips: String
    /// Census name, e.g. "Cleveland County", "Caddo Parish", "Richmond city".
    public var name: String
    /// Two-letter state, e.g. "OK".
    public var state: String
    /// An interior point (roughly the middle of the county).
    public var point: GeoPoint
    /// NWS forecast office(s) responsible for the county, e.g. ["OUN"].
    public var offices: [String]

    public init(fips: String, name: String, state: String, point: GeoPoint, offices: [String] = []) {
        self.fips = fips
        self.name = name
        self.state = state
        self.point = point
        self.offices = offices
    }

    public var id: String { fips }
    /// Two-digit state FIPS code, e.g. "40".
    public var stateFIPS: String { String(fips.prefix(2)) }
    /// "Cleveland County, OK"
    public var displayName: String { "\(CountyDirectory.titleCased(name)), \(state)" }
    /// The name without "County", "Parish", "Borough"... ("Cleveland"), the way scanner sites list counties.
    public var shortName: String { CountyDirectory.shortName(name) }
    /// Key for matching names from other sources ("Saint Louis City" and "St. Louis city" -> "stlouiscity").
    public var matchKey: String { CountyDirectory.matchKey(name) }
}

/// Offline list of every U.S. county (2020 Census gazetteer), with lookups by FIPS, NWS codes, distance and name.
public enum CountyDirectory {
    public static let all: [County] = parse(rawData)

    static let byFIPS: [String: County] = Dictionary(all.map { ($0.fips, $0) }, uniquingKeysWith: { a, _ in a })
    /// Match keys, computed once (same order as `all`).
    static let keys: [String] = all.map(\.matchKey)

    /// "OK" -> "40"
    static let stateCodes: [String: String] = {
        var m: [String: String] = [:]
        for c in all where m[c.state] == nil { m[c.state] = c.stateFIPS }
        return m
    }()

    static func parse(_ raw: String) -> [County] {
        raw.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count >= 5, let lat = Double(f[3]), let lon = Double(f[4]) else { return nil }
            let offices = f.count > 5 ? f[5].split(separator: "/").map(String.init) : []
            return County(fips: String(f[0]), name: String(f[1]), state: String(f[2]), point: GeoPoint(lat: lat, lon: lon), offices: offices)
        }
    }

    public static func county(fips: String) -> County? { byFIPS[fips] }

    /// Two-digit state FIPS code for a state abbreviation ("OK" -> "40").
    public static func stateFIPS(_ abbreviation: String) -> String? { stateCodes[abbreviation.uppercased()] }

    /// State abbreviation for a two-digit FIPS code ("40" -> "OK").
    public static func stateAbbreviation(fips: String) -> String? {
        let code = fips.count == 1 ? "0" + fips : fips
        return stateCodes.first(where: { $0.value == code })?.key
    }

    /// NWS county code ("OKC027") -> Cleveland County, OK. Forecast zone codes ("OKZ027") aren't counties and return nil.
    public static func county(ugc: String) -> County? {
        let u = Array(ugc.uppercased())
        guard u.count == 6, u[2] == "C", let st = stateFIPS(String(u[0...1])) else { return nil }
        return byFIPS[st + String(u[3...5])]
    }

    /// SAME code from an alert ("040027") -> county. The first digit is a part of the county (0 = all of it).
    public static func county(same: String) -> County? {
        let digits = same.filter(\.isNumber)
        guard digits.count == 6 else { return nil }
        return byFIPS[String(digits.suffix(5))]
    }

    /// Counties an alert covers, in the order the alert lists them (SAME codes, then county codes).
    public static func counties(for alert: WeatherAlert) -> [County] {
        var out: [County] = []
        for c in alert.sameCodes.compactMap(county(same:)) + alert.ugc.compactMap(county(ugc:)) where !out.contains(c) {
            out.append(c)
        }
        return out
    }

    /// Closest county by its interior point (good enough as a fallback; borders aren't stored).
    public static func nearest(to p: GeoPoint) -> County? {
        all.min { Geo.distanceMiles($0.point, p) < Geo.distanceMiles($1.point, p) }
    }

    /// Counties whose interior point is within `miles`, nearest first.
    public static func within(miles: Double, of p: GeoPoint) -> [(county: County, miles: Double)] {
        all.compactMap { c -> (county: County, miles: Double)? in
            let d = Geo.distanceMiles(c.point, p)
            return d <= miles ? (c, d) : nil
        }
        .sorted { $0.miles < $1.miles }
    }

    /// Finds counties by name: "cleveland", "cleveland ok", "Cleveland County, OK", "st louis".
    public static func search(_ query: String, limit: Int = 40) -> [County] {
        var words = fold(query).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        guard !words.isEmpty else { return [] }
        var state: String?
        if words.count > 1, let last = words.last, last.count == 2, stateCodes[last.uppercased()] != nil {
            state = last.uppercased()
            words.removeLast()
        }
        let key = matchKey(words.joined(separator: " "))
        guard !key.isEmpty else {
            return state.map { st in all.filter { $0.state == st }.prefix(limit).map { $0 } } ?? []
        }
        var scored: [(County, Int)] = []
        for (c, k) in zip(all, keys) where state == nil || c.state == state {
            let score: Int
            if k == key { score = 0 } else if k.hasPrefix(key) { score = 1 } else if k.contains(key) { score = 2 } else { continue }
            scored.append((c, score))
        }
        return scored.sorted { ($0.1, $0.0.name, $0.0.state) < ($1.1, $1.0.name, $1.0.state) }.prefix(limit).map { $0.0 }
    }

    // MARK: Names

    private static let suffixes = [" city and borough", " census area", " municipality", " municipio", " borough", " county", " parish"]

    /// "Cleveland County" -> "Cleveland", "Juneau City and Borough" -> "Juneau". Independent cities keep "city".
    public static func shortName(_ name: String) -> String {
        let lower = name.lowercased()
        for s in suffixes where lower.hasSuffix(s) {
            return String(name.dropLast(s.count))
        }
        return name
    }

    /// "Baltimore city" -> "Baltimore City"
    public static func titleCased(_ name: String) -> String {
        name.hasSuffix(" city") ? String(name.dropLast(4)) + "City" : name
    }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
    }

    /// Normalizes a county name from any source for matching: lowercase, no accents, punctuation, digits or suffixes,
    /// "Saint" -> "St". "St. Louis city" and "Saint Louis City 3 feeds" both become "stlouiscity".
    public static func matchKey(_ name: String) -> String {
        var s = " " + fold(name).replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "-", with: " ") + " "
        s = s.replacingOccurrences(of: "\\d+", with: " ", options: .regularExpression)
        for w in ["listeners", "listener", "feeds", "feed"] { s = s.replacingOccurrences(of: " \(w) ", with: " ") }
        for w in [" saint ", " sainte ", " ste "] { s = s.replacingOccurrences(of: w, with: " st ") }
        s = s.trimmingCharacters(in: .whitespaces)
        for suffix in suffixes where s.hasSuffix(suffix) {
            s = String(s.dropLast(suffix.count))
            break
        }
        return String(s.unicodeScalars.filter { CharacterSet.lowercaseLetters.contains($0) })
    }
}
