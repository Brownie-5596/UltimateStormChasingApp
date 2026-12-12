import Foundation
import StormRadioCore

/// What you saw.
public enum ObservationKind: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case tornado, funnelCloud, wallCloud, hail, windDamage, windGust, flooding, downedLines, treesDown, vehicleInDitch,
         roadBlocked, heavySnow, blizzard, freezingRain, other

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .tornado: return "Tornado"
        case .funnelCloud: return "Funnel cloud"
        case .wallCloud: return "Rotating wall cloud"
        case .hail: return "Hail"
        case .windDamage: return "Wind damage"
        case .windGust: return "Wind gust"
        case .flooding: return "Flooding"
        case .downedLines: return "Power lines down"
        case .treesDown: return "Trees down"
        case .vehicleInDitch: return "Vehicle in ditch / crash"
        case .roadBlocked: return "Road blocked"
        case .heavySnow: return "Heavy snow"
        case .blizzard: return "Blizzard / whiteout"
        case .freezingRain: return "Freezing rain / ice"
        case .other: return "Something else"
        }
    }

    /// The app's own icon ("uc.…", App/Map/ChaseIcons.xcassets) or an SF Symbol.
    public var systemImage: String {
        switch self {
        case .tornado: return "uc.tornado"
        case .funnelCloud: return "uc.funnel"
        case .wallCloud: return "uc.wallcloud.rotating"
        case .hail: return "uc.hail"
        case .windDamage: return "uc.winddamage"
        case .windGust: return "wind"
        case .flooding: return "uc.flooding"
        case .downedLines: return "bolt.trianglebadge.exclamationmark"
        case .treesDown: return "tree"
        case .vehicleInDitch: return "car.side.rear.and.collision.and.car.side.front"
        case .roadBlocked: return "xmark.octagon"
        case .heavySnow: return "uc.snow"
        case .blizzard: return "uc.groundblizzard"
        case .freezingRain: return "cloud.sleet"
        case .other: return "exclamationmark.bubble"
        }
    }

    /// Lowercase words used in sentences ("a tornado", "power lines down").
    var phrase: String {
        switch self {
        case .tornado: return "a tornado"
        case .funnelCloud: return "a funnel cloud"
        case .wallCloud: return "a rotating wall cloud"
        case .hail: return "hail"
        case .windDamage: return "wind damage"
        case .windGust: return "a strong wind gust"
        case .flooding: return "flooding"
        case .downedLines: return "power lines down"
        case .treesDown: return "trees down"
        case .vehicleInDitch: return "a vehicle in the ditch"
        case .roadBlocked: return "a blocked road"
        case .heavySnow: return "heavy snow"
        case .blizzard: return "blizzard conditions"
        case .freezingRain: return "freezing rain and ice"
        case .other: return "a weather hazard"
        }
    }

    /// Things to ask about for this kind.
    public var usesHailSize: Bool { self == .hail }
    public var usesWind: Bool { self == .windGust || self == .windDamage }
    public var usesSnow: Bool { self == .heavySnow }
    public var usesVisibility: Bool { self == .blizzard }
}

/// One thing you saw, filled in by the report formatter.
public struct Observation: Codable, Hashable, Sendable {
    public var kind: ObservationKind
    public var time: Date
    /// Where you are (from GPS).
    public var observer: GeoPoint?
    /// Where the thing is, relative to you: miles away (0 = right here) and compass direction from you.
    public var distanceMiles: Double
    public var directionFromYou: Double?
    /// Hail size (inches), wind (mph), snow (inches per hour), visibility (miles).
    public var hailInches: Double?
    public var windMph: Double?
    public var windMeasured: Bool
    public var snowInchesPerHour: Double?
    public var visibilityMiles: Double?
    /// Where it's headed (degrees the storm moves toward), if seen.
    public var movingToward: Double?
    public var peopleHurt: Bool
    public var peopleTrapped: Bool
    /// Free text ("debris in the air", "semi on its side, driver out and okay").
    public var details: String

    public init(kind: ObservationKind, time: Date = Date(), observer: GeoPoint? = nil, distanceMiles: Double = 0,
                directionFromYou: Double? = nil, hailInches: Double? = nil, windMph: Double? = nil, windMeasured: Bool = false,
                snowInchesPerHour: Double? = nil, visibilityMiles: Double? = nil, movingToward: Double? = nil,
                peopleHurt: Bool = false, peopleTrapped: Bool = false, details: String = "") {
        self.kind = kind
        self.time = time
        self.observer = observer
        self.distanceMiles = distanceMiles
        self.directionFromYou = directionFromYou
        self.hailInches = hailInches
        self.windMph = windMph
        self.windMeasured = windMeasured
        self.snowInchesPerHour = snowInchesPerHour
        self.visibilityMiles = visibilityMiles
        self.movingToward = movingToward
        self.peopleHurt = peopleHurt
        self.peopleTrapped = peopleTrapped
        self.details = details
    }

    /// Where the event is: the observer moved by the distance and direction given.
    public var eventPoint: GeoPoint? {
        guard let o = observer else { return nil }
        guard distanceMiles > 0, let dir = directionFromYou else { return o }
        return Geo.destination(from: o, bearingDegrees: dir, miles: distanceMiles)
    }
}

/// Who's reporting (from Settings › Local reports › Report formatter).
public struct ReporterInfo: Codable, Hashable, Sendable {
    /// Name used on the phone (the owner's name, typed in Settings).
    public var name: String
    /// "trained storm spotter", "storm chaser"
    public var role: String
    /// Spotter ID from training, if any.
    public var spotterID: String
    /// Hashtags for the X post ("#ndwx").
    public var hashtags: [String]
    /// Line added to the end of the X post (optional).
    public var postSuffix: String

    public init(name: String = "", role: String = "trained storm spotter", spotterID: String = "", hashtags: [String] = [],
                postSuffix: String = "") {
        self.name = name
        self.role = role
        self.spotterID = spotterID
        self.hashtags = hashtags
        self.postSuffix = postSuffix
    }
}

/// An mPING report ready to submit (needs an mPING API key with submit rights) or to type into the mPING app.
public struct MPingReport: Codable, Hashable, Sendable {
    public var category: String
    public var description: String
    public var descriptionID: Int
    public var obtime: Date
    public var lat: Double
    public var lon: Double

    /// The JSON body for `POST https://mping.ou.edu/mping/api/v2/reports`.
    public func body() throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        let obj: [String: Any] = [
            "obtime": iso.string(from: obtime),
            "category": category,
            "description": description,
            "description_id": descriptionID,
            "location": ["type": "Point", "coordinates": [lon, lat]],
        ]
        return try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
    }
}

/// Everything the formatter produced.
public struct FormattedReport: Hashable, Sendable {
    /// What to say when calling the NWS or the sheriff (TTS-friendly, can also be read aloud).
    public var phoneScript: String
    /// Ready-to-paste X post (≤ 280 characters).
    public var xPost: String
    /// Text for SpotterNetwork's web report form (or anywhere else).
    public var spotterNetworkText: String
    /// mPING, when the kind maps to an mPING description and the location is known.
    public var mping: MPingReport?
    /// "3 mi SW of Larimore, Grand Forks County, ND"
    public var locationLine: String
}

/// Turns what you saw into a phone script, an X post, a SpotterNetwork text and an mPING report.
public struct ReportFormatter: Sendable {
    public var reporter: ReporterInfo
    public var gazetteer: LocalGazetteer
    public var timeZone: TimeZone

    public init(reporter: ReporterInfo = ReporterInfo(), gazetteer: LocalGazetteer = .shared, timeZone: TimeZone = .current) {
        self.reporter = reporter
        self.gazetteer = gazetteer
        self.timeZone = timeZone
    }

    static let stateNames: [String: String] = [
        "ND": "North Dakota", "SD": "South Dakota", "NE": "Nebraska", "MN": "Minnesota", "IA": "Iowa", "KS": "Kansas",
        "MO": "Missouri", "WI": "Wisconsin", "CO": "Colorado", "WY": "Wyoming", "MT": "Montana",
    ]

    /// The event's place in words. `county` overrides the nearest-county guess (pass the NWS county when known).
    public func location(_ o: Observation, county: County? = nil) -> (short: String, spoken: String, line: String, state: String?) {
        guard let p = o.eventPoint else {
            return ("location unknown", "at a location I'll describe", "Location unknown", nil)
        }
        let c = (o.distanceMiles > 0 ? nil : county) ?? CountyDirectory.nearest(to: p)
        let rel = gazetteer.nearest(to: p)
        let countyName = c.map { CountyDirectory.shortName($0.name) }
        let st = c?.state ?? rel?.town.state
        let stateName = st.flatMap { Self.stateNames[$0] } ?? st ?? ""
        let short = rel?.short ?? String(format: "%.3f, %.3f", p.lat, p.lon)
        var spoken = rel.map { $0.roundedMiles == 0 ? "in \($0.town.name)" : $0.spoken } ?? "at the coordinates I'll give"
        var line = short
        if let countyName {
            spoken += ", in \(countyName) County"
            line += ", \(countyName) County"
        }
        if !stateName.isEmpty {
            spoken += ", \(stateName)"
            line += ", \(st ?? "")"
        }
        return (short, spoken, line, st)
    }

    /// The headline ("Tornado", "Quarter size hail (1.00 in)", "60 mph wind gust, estimated").
    public func headline(_ o: Observation) -> String {
        switch o.kind {
        case .hail:
            guard let h = o.hailInches else { return "Hail" }
            let name = Spoken.hailObject(h).map { Spoken.capitalizeFirst($0) + " size hail" } ?? "Hail"
            return "\(name) (\(String(format: "%.2f", h)) in)"
        case .windGust, .windDamage:
            guard let w = o.windMph else { return o.kind.label }
            let base = o.kind == .windGust ? "\(Int(w)) mph wind gust" : "Wind damage, \(Int(w)) mph wind"
            return "\(base), \(o.windMeasured ? "measured" : "estimated")"
        case .heavySnow:
            guard let s = o.snowInchesPerHour else { return "Heavy snow" }
            return "Heavy snow, \(Self.number(s)) in per hour"
        case .blizzard:
            guard let v = o.visibilityMiles else { return "Blizzard / whiteout" }
            return "Blizzard / whiteout, visibility \(Self.number(v)) mi"
        default:
            return o.kind.label
        }
    }

    static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "")
    }

    func clock(_ d: Date) -> (text: String, spoken: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "h:mm a"
        let base = f.string(from: d)
        let zone = Self.usZone(timeZone, at: d)
        f.dateFormat = "zzz"
        let abbr = zone?.abbreviation ?? f.string(from: d)
        return ("\(base) \(abbr)", "\(base)\(zone.map { " \($0.word)" } ?? "")")
    }

    /// US time zone word and abbreviation ("Central", "CDT"), worked out from the offset so it is the same on every
    /// system; nil outside the four mainland zones.
    static func usZone(_ tz: TimeZone, at d: Date) -> (word: String, abbreviation: String)? {
        let dst = tz.isDaylightSavingTime(for: d)
        let standardHours = (tz.secondsFromGMT(for: d) - (dst ? 3600 : 0)) / 3600
        let zones: [Int: (String, String)] = [-5: ("Eastern", "E"), -6: ("Central", "C"), -7: ("Mountain", "M"), -8: ("Pacific", "P")]
        guard let (word, letter) = zones[standardHours] else { return nil }
        return (word, "\(letter)\(dst ? "D" : "S")T")
    }

    public func format(_ o: Observation, county: County? = nil) -> FormattedReport {
        let loc = location(o, county: county)
        let time = clock(o.time)
        let head = headline(o)

        // 1. Phone script (TTS-friendly: no abbreviations, "N W S" spelled out).
        var script: [String] = []
        let who = reporter.name.trimmingCharacters(in: .whitespaces)
        var intro = who.isEmpty ? "Hello, I'm a \(reporter.role)" : "Hello, this is \(who), a \(reporter.role)"
        if !reporter.spotterID.isEmpty { intro += ", spotter I D \(reporter.spotterID.map(String.init).joined(separator: " "))" }
        script.append(intro + ", with a report for the N W S.")
        var what = "At \(time.spoken), I \(o.distanceMiles > 0 ? "saw" : "have") \(spokenWhat(o))"
        if o.distanceMiles > 0, let dir = o.directionFromYou {
            what += ", about \(Spoken.plural(Int(o.distanceMiles.rounded()), "mile")) \(Compass.name(for: dir)) of my position"
        }
        script.append(what + ".")
        script.append("The location is \(loc.spoken).")
        if let p = o.eventPoint { script.append(String(format: "Latitude %.3f, longitude %.3f.", p.lat, p.lon)) }
        if let m = o.movingToward { script.append("It is moving \(Compass.name(for: m)).") }
        if o.peopleTrapped { script.append("People are trapped.") }
        if o.peopleHurt { script.append("There are injuries.") }
        let details = o.details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !details.isEmpty { script.append(details.hasSuffix(".") ? details : details + ".") }
        script.append("Thank you.")

        // 2. X post.
        var post = "\(o.kind == .tornado ? "TORNADO" : head) \(loc.line.hasPrefix("Location") ? "" : "\(loc.line) ")at \(time.text)"
        if o.kind == .tornado, o.distanceMiles == 0 { post = "TORNADO at my location, \(loc.line), \(time.text)" }
        post = post.trimmingCharacters(in: .whitespaces) + "."
        if let m = o.movingToward { post += " Moving \(Compass.abbreviation(for: m))." }
        if o.peopleTrapped { post += " People trapped." }
        if o.peopleHurt { post += " Injuries reported." }
        if !details.isEmpty { post += " " + (details.hasSuffix(".") ? details : details + ".") }
        let tags = reporter.hashtags.map { $0.hasPrefix("#") ? $0 : "#" + $0 }.joined(separator: " ")
        let suffix = [reporter.postSuffix.trimmingCharacters(in: .whitespaces), tags].filter { !$0.isEmpty }.joined(separator: " ")
        post = Self.fit(post, suffix: suffix, limit: 280)

        // 3. SpotterNetwork text.
        var sn = ["Type: \(head)", "Time: \(time.text)", "Location: \(loc.line)"]
        if let p = o.eventPoint { sn.append(String(format: "Lat/Lon: %.4f, %.4f", p.lat, p.lon)) }
        if o.distanceMiles > 0, let dir = o.directionFromYou {
            sn.append("Seen from \(Int(o.distanceMiles.rounded())) mi \(Compass.abbreviation(for: (dir + 180).truncatingRemainder(dividingBy: 360)))")
        }
        if let m = o.movingToward { sn.append("Moving: \(Compass.abbreviation(for: m))") }
        if o.peopleTrapped || o.peopleHurt {
            sn.append("People: \([o.peopleTrapped ? "trapped" : nil, o.peopleHurt ? "injured" : nil].compactMap { $0 }.joined(separator: ", "))")
        }
        if !details.isEmpty { sn.append("Notes: \(details)") }

        return FormattedReport(phoneScript: script.joined(separator: " "), xPost: post,
                               spotterNetworkText: sn.joined(separator: "\n"), mping: mping(o), locationLine: loc.line)
    }

    func spokenWhat(_ o: Observation) -> String {
        switch o.kind {
        case .hail:
            guard let h = o.hailInches else { return "hail" }
            return Spoken.hail(h, style: .inchesAndObject)
        case .windGust:
            guard let w = o.windMph else { return "a strong wind gust" }
            return "a \(o.windMeasured ? "measured" : "estimated") \(Int(w)) mile per hour wind gust"
        case .windDamage:
            guard let w = o.windMph else { return "wind damage" }
            return "wind damage, with winds \(o.windMeasured ? "measured" : "estimated") at \(Int(w)) miles per hour"
        case .heavySnow:
            guard let s = o.snowInchesPerHour else { return "heavy snow" }
            return "heavy snow, falling at \(Self.number(s)) inches per hour"
        case .blizzard:
            guard let v = o.visibilityMiles else { return "blizzard conditions" }
            return "blizzard conditions, with visibility of \(Self.number(v)) \(v == 1 ? "mile" : "miles")"
        case .tornado:
            return o.distanceMiles > 0 ? "a tornado on the ground" : "a tornado at my location"
        default:
            return o.kind.phrase
        }
    }

    /// Shortens the body so body + suffix fit in `limit` characters.
    static func fit(_ body: String, suffix: String, limit: Int) -> String {
        let joined = suffix.isEmpty ? body : body + " " + suffix
        if joined.count <= limit { return joined }
        let room = limit - (suffix.isEmpty ? 0 : suffix.count + 1) - 1
        guard room > 20 else { return String(joined.prefix(limit)) }
        let cut = String(body.prefix(room)).trimmingCharacters(in: .whitespaces) + "…"
        return suffix.isEmpty ? cut : cut + " " + suffix
    }

    // MARK: mPING

    /// mPING hail size descriptions (id, top of the size range in inches), from mping.ou.edu/mping/api/v2/description.
    static let mpingHail: [(id: Int, inches: Double, name: String)] = [
        (13, 0.25, "Pea (0.25 in.)"), (14, 0.50, "Half-inch (0.50 in.)"), (15, 0.75, "Dime (0.75 in.)"),
        (16, 1.00, "Quarter (1.00 in.)"), (17, 1.25, "Half Dollar (1.25 in.)"), (18, 1.50, "Ping Pong Ball (1.50 in.)"),
        (19, 1.75, "Golf Ball (1.75 in.)"), (20, 2.00, "Hen Egg (2.00 in.)"), (21, 2.25, "Hen Egg+ (2.25 in.)"),
        (22, 2.50, "Tennis Ball (2.50 in.)"), (23, 2.75, "Baseball (2.75 in.)"), (24, 3.00, "Tea Cup (3.00 in.)"),
        (25, 3.25, "Baseball+ (3.25 in.)"), (26, 3.50, "Baseball++ (3.50 in.)"), (27, 3.75, "Grapefruit- (3.75 in.)"),
        (28, 4.00, "Grapefruit (4.00 in.)"), (29, 4.25, "Grapefruit+ (4.25 in.)"), (30, 4.50, "Softball (4.50 in.)"),
        (31, 4.75, "Softball+ (4.75 in.)"), (32, 99, "Softball++ (>=5.00 in.)"),
    ]

    /// The mPING report for an observation, or nil when mPING has no matching description or the place is unknown.
    public func mping(_ o: Observation) -> MPingReport? {
        guard let p = o.eventPoint else { return nil }
        let pick: (String, Int, String)?
        switch o.kind {
        case .tornado: pick = ("Tornado", 38, "Tornado (on ground)")
        case .hail:
            let size = o.hailInches ?? 0.25
            let h = Self.mpingHail.first { size <= $0.inches + 0.001 } ?? Self.mpingHail.last!
            pick = ("Hail", h.id, h.name)
        case .downedLines: pick = ("Storm Damage", 67, "Power lines torn off poles")
        case .treesDown: pick = ("Storm Damage", 68, "Trees uprooted")
        case .windDamage: pick = ("Storm Damage", 66, "3\u{201D} limbs broken")
        case .flooding: pick = ("Flood", 41, "Street/road flooding; Street/road closed; Vehicles stranded")
        case .heavySnow: pick = ("Rain/Snow", 8, "Snow and/or Graupel")
        case .blizzard: pick = ("Reduced Visibility", 47, "Blowing Snow")
        case .freezingRain: pick = ("Rain/Snow", 4, "Freezing Rain")
        case .roadBlocked: pick = ("Winter Weather Impacts", 56, "Road closure")
        case .funnelCloud, .wallCloud, .windGust, .vehicleInDitch, .other: pick = nil
        }
        guard let (cat, id, desc) = pick else { return nil }
        return MPingReport(category: cat, description: desc, descriptionID: id, obtime: o.time, lat: p.lat, lon: p.lon)
    }
}
