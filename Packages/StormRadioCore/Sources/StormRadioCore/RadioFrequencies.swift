import Foundation

/// A NOAA Weather Radio transmitter.
public struct NWRTransmitter: Codable, Hashable, Identifiable, Sendable {
    /// "WXK85"
    public var callSign: String
    /// "162.400" (MHz)
    public var frequency: String
    /// "Oklahoma City"
    public var site: String
    public var location: String
    public var state: String
    public var point: GeoPoint
    /// Transmitter power in watts.
    public var watts: Int?
    /// "NORMAL", "OUT OF SERVICE", "DEGRADED"
    public var status: String
    /// Office that programs it, e.g. "Norman, OK".
    public var office: String

    public var id: String { "\(callSign)-\(frequency)" }
    public var isOutOfService: Bool { status.uppercased().contains("OUT") }
    public var isDegraded: Bool { status.uppercased().contains("DEGRADED") }

    /// Weather-radio channel number most radios use ("WX2" for 162.400).
    public var weatherChannel: String? { RadioChannels.noaa.first { $0.frequency == frequency }?.name }
}

/// Which NOAA Weather Radio transmitters cover each county (the NWS county coverage listing).
public struct NWRCoverage: Codable, Sendable {
    public struct Entry: Codable, Hashable, Sendable {
        public var transmitter: String
        /// Part of the county it covers ("W", "NORTH"...), empty = all of it.
        public var part: String
    }

    public var transmitters: [String: NWRTransmitter]
    /// County FIPS ("40027") -> transmitters serving it.
    public var counties: [String: [Entry]]
    /// When this list was downloaded (nil = the copy built into the app).
    public var updated: Date?

    public init(transmitters: [String: NWRTransmitter], counties: [String: [Entry]], updated: Date? = nil) {
        self.transmitters = transmitters
        self.counties = counties
        self.updated = updated
    }

    /// The copy built into the app (see tools/make_nwr_table.py).
    public static let bundled: NWRCoverage = {
        var list: [NWRTransmitter] = []
        for line in rawTransmitters.split(separator: "\n") {
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 10, let lat = Double(f[5]), let lon = Double(f[6]) else { continue }
            list.append(NWRTransmitter(callSign: f[0], frequency: f[1], site: f[2], location: f[3], state: f[4], point: GeoPoint(lat: lat, lon: lon),
                                       watts: Int(f[7]), status: f[8], office: f[9]))
        }
        var counties: [String: [Entry]] = [:]
        for line in rawCoverage.split(separator: "\n") {
            let parts = line.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            counties[parts[0]] = parts[1].split(separator: ",").compactMap { item in
                let bits = item.split(separator: ":", maxSplits: 1).map(String.init)
                guard let i = Int(bits[0]), i < list.count else { return nil }
                return Entry(transmitter: list[i].id, part: bits.count > 1 ? bits[1] : "")
            }
        }
        return NWRCoverage(transmitters: Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), counties: counties)
    }()

    public static let sourceURL = URL(string: "https://www.weather.gov/source/nwr/JS/CCL.js")!

    /// Parses the NWS county coverage file (`CCL.js`: `CALLSIGN[12] = "WXK85";` style arrays).
    public static func parseCCL(_ js: String, updated: Date? = Date()) -> NWRCoverage {
        var rows: [Int: [String: String]] = [:]
        let re = try! NSRegularExpression(pattern: #"^(\w+)\[(\d+)\] = "(.*)";\s*$"#, options: [.anchorsMatchLines])
        let ns = js as NSString
        for m in re.matches(in: js, range: NSRange(location: 0, length: ns.length)) {
            guard let i = Int(ns.substring(with: m.range(at: 2))) else { continue }
            rows[i, default: [:]][ns.substring(with: m.range(at: 1))] = ns.substring(with: m.range(at: 3))
        }
        var transmitters: [String: NWRTransmitter] = [:]
        var counties: [String: [Entry]] = [:]
        for i in rows.keys.sorted() {
            let r = rows[i]!
            guard let call = r["CALLSIGN"], !call.isEmpty, let freq = r["FREQ"], !freq.isEmpty,
                  let lat = Double(r["LAT"] ?? ""), let lon = Double(r["LON"] ?? "") else { continue }
            let t = NWRTransmitter(callSign: call, frequency: freq, site: r["SITENAME"] ?? "", location: r["SITELOC"] ?? "", state: r["SITESTATE"] ?? "",
                                   point: GeoPoint(lat: lat, lon: lon), watts: Int(r["PWR"] ?? ""), status: r["STATUS"] ?? "",
                                   office: (r["WFO"] ?? "").replacingOccurrences(of: "|", with: ", "))
            if transmitters[t.id] == nil { transmitters[t.id] = t }
            if let same = r["SAME"], same.count == 6 {
                let e = Entry(transmitter: t.id, part: (r["REMARKS"] ?? "").trimmingCharacters(in: .whitespaces))
                if !(counties[String(same.suffix(5)), default: []].contains(e)) { counties[String(same.suffix(5)), default: []].append(e) }
            }
        }
        return NWRCoverage(transmitters: transmitters, counties: counties, updated: updated)
    }

    /// Rough received signal: power over distance squared (a 1,000 W site 25 miles away beats a 300 W one at 20).
    public static func signal(_ t: NWRTransmitter, from p: GeoPoint) -> Double {
        let d = max(1, Geo.distanceMiles(p, t.point))
        return Double(t.watts ?? 100) / (d * d)
    }

    /// Transmitters serving a county, the one you'll most likely hear best from `point` first.
    public func stations(forCounty fips: String, near point: GeoPoint? = nil) -> [(transmitter: NWRTransmitter, part: String)] {
        let list = (counties[fips] ?? []).compactMap { e in transmitters[e.transmitter].map { (transmitter: $0, part: e.part) } }
        guard let p = point else { return list }
        return list.sorted { Self.signal($0.transmitter, from: p) > Self.signal($1.transmitter, from: p) }
    }

    /// Transmitters within `miles`, nearest first.
    public func nearby(_ p: GeoPoint, miles: Double, limit: Int = 8) -> [(transmitter: NWRTransmitter, miles: Double)] {
        transmitters.values.compactMap { t -> (transmitter: NWRTransmitter, miles: Double)? in
            let d = Geo.distanceMiles(p, t.point)
            return d <= miles ? (t, d) : nil
        }
        .sorted { $0.miles < $1.miles }
        .prefix(limit)
        .map { $0 }
    }

    /// The best station for a county: covering it, in service, closest.
    public func best(forCounty fips: String, near point: GeoPoint?) -> NWRTransmitter? {
        let list = stations(forCounty: fips, near: point).map(\.transmitter)
        return list.first { !$0.isOutOfService } ?? list.first
    }

    /// "Partly: west" for coverage remarks.
    public static func partText(_ part: String) -> String? {
        let p = part.uppercased()
        guard !p.isEmpty, p != "ALL" else { return nil }
        let names = ["N": "north", "S": "south", "E": "east", "W": "west", "C": "central", "NE": "northeast", "NW": "northwest",
                     "SE": "southeast", "SW": "southwest"]
        let words = p.split(whereSeparator: { $0 == "|" || $0 == " " || $0 == "/" }).map { names[String($0)] ?? $0.lowercased() }
        return "covers the " + words.joined(separator: " and ") + " part"
    }
}

/// Channels and links for listening on a handheld (e.g. a Baofeng UV-5R: FM, 136–174 and 400–520 MHz).
public enum RadioChannels {
    public struct Channel: Codable, Hashable, Identifiable, Sendable {
        public var id: String
        public var name: String
        /// MHz, e.g. "146.550"
        public var frequency: String
        /// CTCSS/DCS tone if any ("88.5"), offset notes etc.
        public var tone: String
        public var note: String

        public init(id: String = UUID().uuidString, name: String, frequency: String, tone: String = "", note: String = "") {
            self.id = id
            self.name = name
            self.frequency = frequency
            self.tone = tone
            self.note = note
        }
    }

    /// NOAA Weather Radio channels (the WX numbering most radios use).
    public static let noaa: [Channel] = [
        ("WX1", "162.550"), ("WX2", "162.400"), ("WX3", "162.475"), ("WX4", "162.425"),
        ("WX5", "162.450"), ("WX6", "162.500"), ("WX7", "162.525"),
    ].map { Channel(id: "noaa-\($0.0)", name: $0.0, frequency: $0.1) }

    /// Calling and simplex frequencies chasers and spotters commonly use.
    public static let simplex: [Channel] = [
        Channel(id: "2m-call", name: "2 m national simplex calling", frequency: "146.520", note: "Ham. Simplex, no tone."),
        Channel(id: "2m-chase", name: "2 m simplex used by many storm chasers/spotters", frequency: "146.550", note: "Ham. Simplex, no tone."),
        Channel(id: "70cm-call", name: "70 cm national simplex calling", frequency: "446.000", note: "Ham. Simplex, no tone."),
    ]

    /// FRS / GMRS channels 1–22 (simplex frequencies).
    public static let frsGMRS: [Channel] = [
        "462.5625", "462.5875", "462.6125", "462.6375", "462.6625", "462.6875", "462.7125",
        "467.5625", "467.5875", "467.6125", "467.6375", "467.6625", "467.6875", "467.7125",
        "462.5500", "462.5750", "462.6000", "462.6250", "462.6500", "462.6750", "462.7000", "462.7250",
    ].enumerated().map { i, f in Channel(id: "frs-\(i + 1)", name: "FRS/GMRS \(i + 1)", frequency: f) }

    /// MURS (license-free VHF business/personal channels).
    public static let murs: [Channel] = ["151.820", "151.880", "151.940", "154.570", "154.600"]
        .enumerated().map { i, f in Channel(id: "murs-\(i + 1)", name: "MURS \(i + 1)", frequency: f) }

    /// RepeaterBook's "repeaters near" search (2 m and 70 cm FM, on the air).
    public static func repeaterBookURL(near p: GeoPoint, miles: Int = 30) -> URL {
        var c = URLComponents(string: "https://www.repeaterbook.com/repeaters/prox2_result.php")!
        c.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.4f", p.lat)), URLQueryItem(name: "long", value: String(format: "%.4f", p.lon)),
            URLQueryItem(name: "distance", value: String(max(1, min(200, miles)))), URLQueryItem(name: "Dunit", value: "m"),
            URLQueryItem(name: "band[]", value: "4"), URLQueryItem(name: "band[]", value: "16"),
            URLQueryItem(name: "mode[]", value: "1"), URLQueryItem(name: "status_id", value: "1"),
        ]
        return c.url!
    }

    /// RadioReference's frequency list for a county (same county ids as Broadcastify) or a state.
    public static func radioReferenceCounty(ctid: Int) -> URL { URL(string: "https://www.radioreference.com/db/browse/ctid/\(ctid)")! }
    public static func radioReferenceState(stateFIPS: String) -> URL {
        URL(string: "https://www.radioreference.com/db/browse/stid/\(Int(stateFIPS) ?? 0)")!
    }
}

/// Settings for the radio page (shared by all profiles).
public struct RadioSettings: Codable, Hashable, Sendable {
    /// Your own channels (a chaser channel, a club repeater…).
    public var myChannels: [RadioChannels.Channel]
    /// Say/post the local NOAA Weather Radio station when you drive into a new county.
    public var newCountyMode: AnnounceMode
    public var repeaterMiles: Int

    public init(myChannels: [RadioChannels.Channel] = [], newCountyMode: AnnounceMode = .off, repeaterMiles: Int = 30) {
        self.myChannels = myChannels
        self.newCountyMode = newCountyMode
        self.repeaterMiles = repeaterMiles
    }
}

/// "Now in McClain County. NOAA Weather Radio 162.400 from Oklahoma City."
public enum RadioAnnouncer {
    public static func countyChange(_ county: County, coverage: NWRCoverage, point: GeoPoint?, mode: AnnounceMode, now: Date) -> Announcement {
        var text = "Now in \(county.displayName.replacingOccurrences(of: ", \(county.state)", with: ""))."
        let stations = coverage.stations(forCounty: county.fips, near: point).map(\.transmitter).filter { !$0.isOutOfService }
        if let s = stations.first {
            text += " NOAA Weather Radio \(s.frequency) from \(s.site)"
            if stations.count > 1 { text += ", or \(stations[1].frequency) from \(stations[1].site)" }
            text += "."
        }
        return Announcement(date: now, category: .location, title: "Now in \(county.displayName)", spokenText: text, detailText: text,
                            mode: mode, tone: .blip, priority: 2, notify: mode != .off, kind: "county")
    }
}
