import Foundation
import ChaseKit
import StormRadioCore

// Everything the chase log stores. Files are written by the app and read back leniently: a field that's missing
// (from an older version of the app) gets its default, so add new fields as optionals or with a default in `init(from:)`.

extension KeyedDecodingContainer {
    /// The value for `key`, or `fallback` when it's missing or unreadable.
    func value<T: Decodable>(_ key: Key, _ fallback: T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
    }
}

// MARK: Marks

/// Where a mark came from.
public enum MarkSource: String, Codable, CaseIterable, Sendable {
    case screen, shortcut, key, volume, other

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MarkSource(rawValue: raw) ?? .other
    }

    public var title: String {
        switch self {
        case .screen: return "MARK button"
        case .shortcut: return "Siri / Shortcut"
        case .key: return "Remote or keyboard"
        case .volume: return "Volume button"
        case .other: return "Other"
        }
    }
}

/// Labels offered for a mark (free text is allowed too).
public enum MarkLabels {
    public struct Label: Hashable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        /// The app's own icon ("uc.funnel", drawn in App/Map/ChaseIcons.xcassets) or an SF Symbol.
        public let systemImage: String
    }

    public static let all: [Label] = [
        Label(name: "tornado", systemImage: "uc.tornado"),
        Label(name: "funnel", systemImage: "uc.funnel"),
        Label(name: "wall cloud", systemImage: "uc.wallcloud"),
        Label(name: "rotating wall cloud", systemImage: "uc.wallcloud.rotating"),
        Label(name: "shelf cloud", systemImage: "uc.shelfcloud"),
        Label(name: "structure", systemImage: "uc.structure"),
        Label(name: "lightning", systemImage: "uc.lightning"),
        Label(name: "hail", systemImage: "uc.hail"),
        Label(name: "damage", systemImage: "uc.winddamage"),
        Label(name: "flooding", systemImage: "uc.flooding"),
        Label(name: "sprite", systemImage: "uc.sprite"),
        Label(name: "ground blizzard", systemImage: "uc.groundblizzard"),
        Label(name: "snow band", systemImage: "uc.snow"),
        Label(name: "funny", systemImage: "face.smiling"),
    ]

    public static func systemImage(for label: String?) -> String {
        guard let l = label?.lowercased() else { return "mappin" }
        return all.first { $0.name == l }?.systemImage ?? "tag"
    }
}

/// One marked moment: time to the second, where you were and which way you were going.
public struct ChaseMark: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var lat: Double?
    public var lon: Double?
    /// Horizontal accuracy of the position, meters.
    public var accuracy: Double?
    /// Meters per second.
    public var speed: Double?
    /// Direction of travel, degrees clockwise from true north.
    public var heading: Double?
    public var label: String?
    public var note: String?
    public var source: MarkSource
    /// The position was filled in from a GPS fix that came after the mark (seconds later).
    public var positionDelaySeconds: Double?

    public init(id: String = UUID().uuidString, time: Date, lat: Double? = nil, lon: Double? = nil, accuracy: Double? = nil,
                speed: Double? = nil, heading: Double? = nil, label: String? = nil, note: String? = nil, source: MarkSource = .screen,
                positionDelaySeconds: Double? = nil) {
        self.id = id
        self.time = time
        self.lat = lat
        self.lon = lon
        self.accuracy = accuracy
        self.speed = speed
        self.heading = heading
        self.label = label
        self.note = note
        self.source = source
        self.positionDelaySeconds = positionDelaySeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        time = try c.decode(Date.self, forKey: .time)
        lat = c.value(.lat, nil)
        lon = c.value(.lon, nil)
        accuracy = c.value(.accuracy, nil)
        speed = c.value(.speed, nil)
        heading = c.value(.heading, nil)
        label = c.value(.label, nil)
        note = c.value(.note, nil)
        source = c.value(.source, .other)
        positionDelaySeconds = c.value(.positionDelaySeconds, nil)
    }

    public var point: GeoPoint? {
        guard let lat, let lon else { return nil }
        return GeoPoint(lat: lat, lon: lon)
    }

    /// Where the mark is and how good that position is: "47.9000, -97.0000 · ±80 m · position from 4 min earlier".
    public var positionText: String? {
        guard let lat, let lon else { return nil }
        var parts = [String(format: "%.4f, %.4f", lat, lon)]
        if let a = accuracy, a > 25 { parts.append(a >= 1000 ? String(format: "±%.1f km", a / 1000) : "±\(Int(a.rounded())) m") }
        if let d = positionDelaySeconds, abs(d) >= 30 {
            let much = abs(d) < 90 ? "\(Int(abs(d).rounded())) s" : "\(Int((abs(d) / 60).rounded())) min"
            parts.append("position from \(much) \(d < 0 ? "earlier" : "later")")
        }
        return parts.joined(separator: " · ")
    }

    /// Fills in position, speed and heading from a GPS point.
    public mutating func locate(_ p: TrackPoint) {
        lat = p.lat
        lon = p.lon
        accuracy = p.accuracy
        speed = p.speed
        heading = p.course
        let delay = p.time.timeIntervalSince(time)
        positionDelaySeconds = abs(delay) >= 1 ? delay : nil
        if abs(delay) > 60 {         // a minute off: the place is still useful, the speed and heading aren't
            speed = nil
            heading = nil
        }
    }

    public var exportMark: ExportMark {
        var noteParts: [String] = []
        if let note, !note.isEmpty { noteParts.append(note) }
        return ExportMark(id: id, time: time, lat: lat, lon: lon, heading: heading, label: label,
                          note: noteParts.isEmpty ? nil : noteParts.joined(separator: " "))
    }
}

// MARK: Chase pieces

/// The decision journal: what you targeted and why, and what you learned.
public struct DecisionJournal: Codable, Hashable, Sendable {
    public var target: String
    public var reasoning: String
    public var backupTarget: String
    public var setupPlace: String
    public var whatHappened: String
    public var lessons: String

    public init(target: String = "", reasoning: String = "", backupTarget: String = "", setupPlace: String = "",
                whatHappened: String = "", lessons: String = "") {
        self.target = target
        self.reasoning = reasoning
        self.backupTarget = backupTarget
        self.setupPlace = setupPlace
        self.whatHappened = whatHappened
        self.lessons = lessons
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        target = c.value(.target, "")
        reasoning = c.value(.reasoning, "")
        backupTarget = c.value(.backupTarget, "")
        setupPlace = c.value(.setupPlace, "")
        whatHappened = c.value(.whatHappened, "")
        lessons = c.value(.lessons, "")
    }

    public var isEmpty: Bool {
        [target, reasoning, backupTarget, setupPlace, whatHappened, lessons].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// A timestamped thought during the chase ("dropping south to the warm front", "cell 2 is the one").
public struct JournalEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var text: String
    public var lat: Double?
    public var lon: Double?

    public init(id: String = UUID().uuidString, time: Date, text: String, lat: Double? = nil, lon: Double? = nil) {
        self.id = id
        self.time = time
        self.text = text
        self.lat = lat
        self.lon = lon
    }
}

/// A fill-up, entered by hand.
public struct FuelFill: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var gallons: Double?
    public var pricePerGallon: Double?
    /// What you paid. When empty, gallons × price.
    public var total: Double?
    public var odometer: Double?
    public var place: String?
    public var lat: Double?
    public var lon: Double?
    public var note: String?

    public init(id: String = UUID().uuidString, time: Date, gallons: Double? = nil, pricePerGallon: Double? = nil, total: Double? = nil,
                odometer: Double? = nil, place: String? = nil, lat: Double? = nil, lon: Double? = nil, note: String? = nil) {
        self.id = id
        self.time = time
        self.gallons = gallons
        self.pricePerGallon = pricePerGallon
        self.total = total
        self.odometer = odometer
        self.place = place
        self.lat = lat
        self.lon = lon
        self.note = note
    }

    public var cost: Double? {
        if let total { return total }
        if let g = gallons, let p = pricePerGallon { return g * p }
        return nil
    }
}

/// Other money spent on a chase.
public struct ChaseExpense: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case food, lodging, gear, other

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var title: String { rawValue.capitalized }
    }

    public var id: String
    public var time: Date
    public var kind: Kind
    public var amount: Double
    public var note: String?

    public init(id: String = UUID().uuidString, time: Date, kind: Kind = .food, amount: Double, note: String? = nil) {
        self.id = id
        self.time = time
        self.kind = kind
        self.amount = amount
        self.note = note
    }
}

/// A Kestrel reading typed in by hand (the owner's Kestrel 3000: wind, temperature, humidity, dewpoint, wind chill,
/// heat index; no pressure). Stamped with time and place.
public struct KestrelReading: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var time: Date
    public var lat: Double?
    public var lon: Double?
    public var tempF: Double?
    public var dewpointF: Double?
    public var humidity: Double?
    /// Current wind, mph.
    public var windMph: Double?
    public var windAvgMph: Double?
    public var gustMph: Double?
    /// Wind direction (degrees it blows from), if you noted it.
    public var windFromDegrees: Double?
    /// Inches of mercury. The 3000 has no barometer: fill from the nearest observation or leave empty.
    public var pressureInHg: Double?
    public var windChillF: Double?
    public var heatIndexF: Double?
    public var note: String?

    public init(id: String = UUID().uuidString, time: Date, lat: Double? = nil, lon: Double? = nil, tempF: Double? = nil,
                dewpointF: Double? = nil, humidity: Double? = nil, windMph: Double? = nil, windAvgMph: Double? = nil, gustMph: Double? = nil,
                windFromDegrees: Double? = nil, pressureInHg: Double? = nil, windChillF: Double? = nil, heatIndexF: Double? = nil, note: String? = nil) {
        self.id = id
        self.time = time
        self.lat = lat
        self.lon = lon
        self.tempF = tempF
        self.dewpointF = dewpointF
        self.humidity = humidity
        self.windMph = windMph
        self.windAvgMph = windAvgMph
        self.gustMph = gustMph
        self.windFromDegrees = windFromDegrees
        self.pressureInHg = pressureInHg
        self.windChillF = windChillF
        self.heatIndexF = heatIndexF
        self.note = note
    }

    /// Fills the gaps you can work out: dewpoint from humidity (or the other way), wind chill, heat index.
    public func completed() -> KestrelReading {
        var r = self
        if r.dewpointF == nil, let t = r.tempF, let rh = r.humidity { r.dewpointF = WeatherMath.dewpointF(tempF: t, humidity: rh) }
        if r.humidity == nil, let t = r.tempF, let td = r.dewpointF { r.humidity = WeatherMath.humidity(tempF: t, dewpointF: td) }
        if r.windChillF == nil, let t = r.tempF, let v = r.windMph ?? r.windAvgMph { r.windChillF = WeatherMath.windChillF(tempF: t, windMph: v) }
        if r.heatIndexF == nil, let t = r.tempF, let rh = r.humidity { r.heatIndexF = WeatherMath.heatIndexF(tempF: t, humidity: rh) }
        return r
    }

    public var isEmpty: Bool {
        tempF == nil && dewpointF == nil && humidity == nil && windMph == nil && windAvgMph == nil && gustMph == nil && pressureInHg == nil
    }
}

/// A photo saved with the chase or a recovery (the file sits in the chase log's Photos folder).
public struct PhotoRef: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case general, before, after

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .general
        }
    }

    public var id: String
    public var fileName: String
    public var time: Date
    public var kind: Kind
    public var caption: String?

    public init(id: String = UUID().uuidString, fileName: String, time: Date, kind: Kind = .general, caption: String? = nil) {
        self.id = id
        self.fileName = fileName
        self.time = time
        self.kind = kind
        self.caption = caption
    }
}

/// A storm report near your route (copied from the radio's reports so it stays after they age out).
public struct NearbyReport: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var source: String
    public var category: String
    public var typeText: String
    public var magnitude: Double?
    public var unit: String?
    public var place: String?
    public var county: String?
    public var state: String?
    public var remark: String?
    public var time: Date
    public var lat: Double
    public var lon: Double
    /// Closest your route came to it, miles.
    public var closestMiles: Double

    public init(_ r: StormReport, closestMiles: Double) {
        id = r.id
        source = r.source.rawValue
        category = r.category.rawValue
        typeText = r.typeText
        magnitude = r.magnitude
        unit = r.unit
        place = r.place
        county = r.county
        state = r.state
        remark = r.remark
        time = r.eventTime
        lat = r.point.lat
        lon = r.point.lon
        self.closestMiles = closestMiles
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }

    /// "Tornado · 2 ENE Mcintyre", "Hail 1.75 in · Cass, ND".
    public var title: String {
        var s = typeText.prefix(1).uppercased() + typeText.dropFirst()
        if let m = magnitude {
            let u = unit ?? ""
            s += " " + (m == m.rounded() ? String(Int(m)) : String(format: "%.2f", m)) + (u.isEmpty ? "" : " \(u)")
        }
        if let p = place, !p.isEmpty { s += " · \(p)" } else if let c = county { s += " · \(c)\(state.map { ", \($0)" } ?? "")" }
        return s
    }
}

// MARK: Chase

/// One chase: a time window over the shared GPS track, plus everything you add.
public struct ChaseRecord: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var start: Date
    /// nil while the chase is open.
    public var end: Date?
    /// The device's time zone when the chase started (for local times on the PC).
    public var timeZoneID: String
    public var autoStarted: Bool
    public var journal: DecisionJournal
    public var journalEntries: [JournalEntry]
    public var tornadoCount: Int
    public var largestHailInches: Double?
    public var notes: String
    /// Free tags ("winter", "ground blizzard", "bust", "night").
    public var tags: [String]
    public var photos: [PhotoRef]
    public var fuel: [FuelFill]
    public var expenses: [ChaseExpense]
    public var kestrel: [KestrelReading]
    /// Every warning version seen while the chase was open (the polygons the "inside" times come from).
    public var warnings: [WarningSnapshot]
    public var reports: [NearbyReport]
    /// When you woke up (for the fatigue tracker).
    public var wakeTime: Date?
    /// Worked out from the track; refreshed while open and when the chase ends.
    public var summary: ChaseSummary?

    public init(id: String = UUID().uuidString, title: String, start: Date, end: Date? = nil, timeZoneID: String = TimeZone.current.identifier,
                autoStarted: Bool = false, journal: DecisionJournal = DecisionJournal(), journalEntries: [JournalEntry] = [], tornadoCount: Int = 0,
                largestHailInches: Double? = nil, notes: String = "", tags: [String] = [], photos: [PhotoRef] = [], fuel: [FuelFill] = [],
                expenses: [ChaseExpense] = [], kestrel: [KestrelReading] = [], warnings: [WarningSnapshot] = [], reports: [NearbyReport] = [],
                wakeTime: Date? = nil, summary: ChaseSummary? = nil) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.timeZoneID = timeZoneID
        self.autoStarted = autoStarted
        self.journal = journal
        self.journalEntries = journalEntries
        self.tornadoCount = tornadoCount
        self.largestHailInches = largestHailInches
        self.notes = notes
        self.tags = tags
        self.photos = photos
        self.fuel = fuel
        self.expenses = expenses
        self.kestrel = kestrel
        self.warnings = warnings
        self.reports = reports
        self.wakeTime = wakeTime
        self.summary = summary
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        title = c.value(.title, "Chase")
        start = try c.decode(Date.self, forKey: .start)
        end = c.value(.end, nil)
        timeZoneID = c.value(.timeZoneID, TimeZone.current.identifier)
        autoStarted = c.value(.autoStarted, false)
        journal = c.value(.journal, DecisionJournal())
        journalEntries = c.value(.journalEntries, [])
        tornadoCount = c.value(.tornadoCount, 0)
        largestHailInches = c.value(.largestHailInches, nil)
        notes = c.value(.notes, "")
        tags = c.value(.tags, [])
        photos = c.value(.photos, [])
        fuel = c.value(.fuel, [])
        expenses = c.value(.expenses, [])
        kestrel = c.value(.kestrel, [])
        warnings = c.value(.warnings, [])
        reports = c.value(.reports, [])
        wakeTime = c.value(.wakeTime, nil)
        summary = c.value(.summary, nil)
    }

    public var isOpen: Bool { end == nil }

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }

    /// End, or `now` while open.
    public func effectiveEnd(now: Date = Date()) -> Date { end ?? now }

    public func contains(_ date: Date, now: Date = Date()) -> Bool { date >= start && date <= effectiveEnd(now: now) }

    public var fuelCost: Double { fuel.compactMap(\.cost).reduce(0, +) }
    public var otherCost: Double { expenses.map(\.amount).reduce(0, +) }
    public var totalCost: Double { fuelCost + otherCost }
    public var gallons: Double { fuel.compactMap(\.gallons).reduce(0, +) }

    /// "Chase 2026-05-14" style default title, in the chase's own time zone.
    public static func defaultTitle(start: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "EEE MMM d, yyyy"
        return "Chase \(f.string(from: start))"
    }
}
