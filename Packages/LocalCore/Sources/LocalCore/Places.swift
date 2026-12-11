import Foundation
import StormRadioCore

/// A town (Census incorporated place or CDP).
public struct LocalTown: Hashable, Sendable {
    public var name: String
    public var state: String
    public var point: GeoPoint

    public init(name: String, state: String, point: GeoPoint) {
        self.name = name
        self.state = state
        self.point = point
    }
}

/// Where a point is relative to the nearest town.
public struct RelativeLocation: Hashable, Sendable {
    public var town: LocalTown
    public var miles: Double
    /// From the town to the point, degrees.
    public var bearing: Double

    /// Whole miles, rounded; 0 means "in town".
    public var roundedMiles: Int { miles < 0.75 ? 0 : max(1, Int(miles.rounded())) }
    /// "SW"
    public var direction: String { Compass.abbreviation(for: bearing) }

    /// "3 mi SW of Larimore" or "Larimore".
    public var short: String { roundedMiles == 0 ? town.name : "\(roundedMiles) mi \(direction) of \(town.name)" }

    /// "3 miles southwest of Larimore" or "in Larimore".
    public var spoken: String {
        roundedMiles == 0 ? "in \(town.name)"
            : "\(Spoken.plural(roundedMiles, "mile")) \(Compass.name(for: bearing)) of \(town.name)"
    }
}

/// The bundled town list (ND, SD, NE, MN, IA, KS and neighbors; Census 2025 gazetteer, built by
/// `tools/build_whotocall.py`). Works offline.
public final class LocalGazetteer: @unchecked Sendable {
    public static let shared = LocalGazetteer()

    public let towns: [LocalTown]
    private let byName: [String: [Int]]

    public init(towns: [LocalTown]) {
        self.towns = towns
        var idx: [String: [Int]] = [:]
        for (i, t) in towns.enumerated() { idx[Self.key(t.name), default: []].append(i) }
        byName = idx
    }

    /// Loads `places.txt` from the package (empty if it's missing).
    public convenience init() {
        let url = Bundle.module.url(forResource: "places", withExtension: "txt")
        let text = url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        self.init(towns: Self.parse(text))
    }

    /// "ST|Name|lat|lon" lines; "#" lines are comments.
    public static func parse(_ text: String) -> [LocalTown] {
        text.split(separator: "\n").compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let f = line.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count >= 4, let lat = Double(f[2]), let lon = Double(f[3]) else { return nil }
            return LocalTown(name: String(f[1]), state: String(f[0]), point: GeoPoint(lat: lat, lon: lon))
        }
    }

    static func key(_ name: String) -> String {
        LocalText.words(name.replacingOccurrences(of: "Saint ", with: "St ")).joined(separator: " ")
            .replacingOccurrences(of: "saint ", with: "st ")
    }

    /// The nearest town.
    public func nearest(to p: GeoPoint) -> RelativeLocation? {
        var best: (Int, Double)?
        for (i, t) in towns.enumerated() {
            // Cheap box test first (about 70 miles).
            guard abs(t.point.lat - p.lat) < 1, abs(t.point.lon - p.lon) < 1.5 else { continue }
            let d = Geo.distanceMiles(p, t.point)
            if best == nil || d < best!.1 { best = (i, d) }
        }
        if best == nil {
            for (i, t) in towns.enumerated() {
                let d = Geo.distanceMiles(p, t.point)
                if best == nil || d < best!.1 { best = (i, d) }
            }
        }
        guard let (i, d) = best else { return nil }
        let town = towns[i]
        return RelativeLocation(town: town, miles: d, bearing: Geo.bearing(from: town.point, to: p))
    }

    /// Towns with this name, optionally in one state, nearest to `near` first.
    public func find(_ name: String, state: String? = nil, near: GeoPoint? = nil) -> [LocalTown] {
        let list = (byName[Self.key(name)] ?? []).map { towns[$0] }.filter { state == nil || $0.state == state!.uppercased() }
        guard let near else { return list }
        return list.sorted { Geo.distanceMiles($0.point, near) < Geo.distanceMiles($1.point, near) }
    }
}

/// Finds a place in report text: "3 mi SW of Larimore", "2 ENE Mcintyre", "Larimore, ND", "Grand Forks County",
/// or a town name near you. Offline.
public struct LocalGeocoder: Sendable {
    public var gazetteer: LocalGazetteer
    /// Only guess bare town names within this many miles of you (names like "Lincoln" exist everywhere).
    public var townRadiusMiles: Double

    public init(gazetteer: LocalGazetteer = .shared, townRadiusMiles: Double = 150) {
        self.gazetteer = gazetteer
        self.townRadiusMiles = townRadiusMiles
    }

    static let directions = "NNE|NNW|ENE|ESE|SSE|SSW|WNW|WSW|NE|NW|SE|SW|N|E|S|W"
    static let stateNames: [String: String] = [
        "north dakota": "ND", "south dakota": "SD", "nebraska": "NE", "minnesota": "MN", "iowa": "IA", "kansas": "KS",
        "missouri": "MO", "wisconsin": "WI", "colorado": "CO", "wyoming": "WY", "montana": "MT",
    ]

    /// The best place found in `text`, or nil.
    public func locate(_ text: String, near you: GeoPoint?, states: [String] = []) -> LocalPlace? {
        if let p = relative(text, near: you) { return p }
        if let p = townWithState(text, near: you) { return p }
        if let p = county(text, near: you, states: states) { return p }
        if let you, let p = bareTown(text, near: you) { return p }
        return nil
    }

    /// "3 mi SW of Larimore", "3 miles southwest of Larimore", "2 ENE Mcintyre".
    func relative(_ text: String, near you: GeoPoint?) -> LocalPlace? {
        let long = "north(?:east|west)?|south(?:east|west)?|east|west"
        let pattern = "(\\d+(?:\\.\\d+)?)\\s*(?:mi(?:les?)?\\.?)?\\s+(\(Self.directions)|\(long))\\s+(?:of\\s+)?([A-Z][A-Za-z.'-]+(?:\\s[A-Z][A-Za-z.'-]+){0,2})"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            guard let miles = Double(ns.substring(with: m.range(at: 1))) else { continue }
            let dirWord = ns.substring(with: m.range(at: 2))
            guard let deg = Compass.degrees(abbreviation: Self.abbreviation(dirWord)) else { continue }
            // Try the longest name first ("Grand Forks AFB" → "Grand Forks").
            var words = ns.substring(with: m.range(at: 3)).split(separator: " ").map(String.init)
            while !words.isEmpty {
                let name = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
                if let town = gazetteer.find(name, near: you).first {
                    let p = Geo.destination(from: town.point, bearingDegrees: deg, miles: miles)
                    let county = CountyDirectory.nearest(to: p)
                    return LocalPlace(name: "\(Int(miles.rounded())) mi \(Self.abbreviation(dirWord)) of \(town.name)",
                                      county: county.map { CountyDirectory.shortName($0.name) }, countyFIPS: county?.fips,
                                      state: town.state, lat: p.lat, lon: p.lon, precision: .exact)
                }
                words.removeLast()
            }
        }
        return nil
    }

    static func abbreviation(_ word: String) -> String {
        let w = word.lowercased()
        let map = ["north": "N", "south": "S", "east": "E", "west": "W", "northeast": "NE", "northwest": "NW",
                   "southeast": "SE", "southwest": "SW"]
        return map[w] ?? word.uppercased()
    }

    /// "Larimore, ND" or "Larimore, North Dakota".
    func townWithState(_ text: String, near you: GeoPoint?) -> LocalPlace? {
        let states = "ND|SD|NE|MN|IA|KS|MO|WI|CO|WY|MT|" + Self.stateNames.keys.map { $0.capitalized }.joined(separator: "|")
        let pattern = "([A-Z][A-Za-z.'-]+(?:\\s[A-Z][A-Za-z.'-]+){0,2}),?\\s+(\(states))\\b"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let rawState = ns.substring(with: m.range(at: 2))
            let st = Self.stateNames[rawState.lowercased()] ?? rawState.uppercased()
            var words = ns.substring(with: m.range(at: 1)).split(separator: " ").map(String.init)
            while !words.isEmpty {
                if let town = gazetteer.find(words.joined(separator: " "), state: st).first {
                    return place(for: town, precision: .town)
                }
                words.removeFirst()
            }
        }
        return nil
    }

    /// "Grand Forks County" / "Grand Forks Co." (the closest county of that name to you, or in your states).
    func county(_ text: String, near you: GeoPoint?, states: [String]) -> LocalPlace? {
        guard let re = try? NSRegularExpression(pattern: "([A-Z][A-Za-z.'-]+(?:\\s[A-Z][A-Za-z.'-]+){0,2})\\s+(?:County|Co\\.?)(?![a-z])")
        else { return nil }
        let ns = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var words = ns.substring(with: m.range(at: 1)).split(separator: " ").map(String.init)
            while !words.isEmpty {
                let name = words.joined(separator: " ")
                let matches = CountyDirectory.search(name, limit: 60).filter {
                    CountyDirectory.matchKey($0.name) == CountyDirectory.matchKey(name)
                        && (states.isEmpty || states.contains($0.state))
                }
                let pick = you.map { y in matches.min { Geo.distanceMiles($0.point, y) < Geo.distanceMiles($1.point, y) } }
                    ?? matches.first
                if let c = pick ?? nil {
                    return LocalPlace(name: nil, county: CountyDirectory.shortName(c.name), countyFIPS: c.fips, state: c.state,
                                      lat: c.point.lat, lon: c.point.lon, precision: .county)
                }
                words.removeFirst()
            }
        }
        return nil
    }

    /// A capitalized town name within `townRadiusMiles` of you ("Tree down in Larimore").
    func bareTown(_ text: String, near you: GeoPoint) -> LocalPlace? {
        guard let re = try? NSRegularExpression(pattern: "\\b([A-Z][a-z]+(?:\\s[A-Z][a-z]+){0,2})") else { return nil }
        let ns = text as NSString
        var best: (LocalTown, Double, Int)?
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let phrase = ns.substring(with: m.range(at: 1)).split(separator: " ").map(String.init)
            // Every run of words inside the capitalized phrase, longest first.
            for len in stride(from: phrase.count, through: 1, by: -1) {
                for start in 0...(phrase.count - len) {
                    let name = phrase[start..<(start + len)].joined(separator: " ")
                    guard name.count > 3, !Self.commonWords.contains(name.lowercased()) else { continue }
                    guard let town = gazetteer.find(name, near: you).first else { continue }
                    let d = Geo.distanceMiles(town.point, you)
                    guard d <= townRadiusMiles else { continue }
                    // Prefer longer names, then closer towns.
                    if best == nil || len > best!.2 || (len == best!.2 && d < best!.1) { best = (town, d, len) }
                }
            }
        }
        return best.map { place(for: $0.0, precision: .town) }
    }

    /// Capitalized words that are also town names somewhere but usually aren't meant as one.
    static let commonWords: Set<String> = [
        "storm", "tornado", "warning", "watch", "police", "sheriff", "fire", "highway", "county", "north", "south", "east",
        "west", "central", "center", "power", "trees", "tree", "hail", "wind", "rain", "snow", "road", "main", "first",
        "union", "liberty", "friend", "hope", "plenty", "ideal", "bonanza", "superior", "commerce", "industry", "lone",
        "rock", "river", "lake", "valley", "spring", "springs", "park", "city", "town", "today", "update", "breaking",
        "alert", "emergency", "weather", "service", "national", "state", "patrol", "traffic", "crash", "accident",
    ]

    func place(for town: LocalTown, precision: LocalPlacePrecision) -> LocalPlace {
        let county = CountyDirectory.nearest(to: town.point)
        return LocalPlace(name: town.name, county: county.map { CountyDirectory.shortName($0.name) }, countyFIPS: county?.fips,
                          state: town.state, lat: town.point.lat, lon: town.point.lon, precision: precision)
    }
}
