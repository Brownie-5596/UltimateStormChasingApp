import Foundation

/// The other vehicle in a recovery.
public struct VehicleInfo: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case car, crossover, suv, pickup, van, semi, other

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var title: String {
            switch self {
            case .car: return "Car"
            case .crossover: return "Crossover"
            case .suv: return "SUV"
            case .pickup: return "Pickup"
            case .van: return "Van"
            case .semi: return "Semi"
            case .other: return "Other"
            }
        }
    }

    public var kind: Kind
    public var make: String
    public var model: String
    public var year: String
    public var color: String

    public init(kind: Kind = .car, make: String = "", model: String = "", year: String = "", color: String = "") {
        self.kind = kind
        self.make = make
        self.model = model
        self.year = year
        self.color = color
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, .car)
        make = c.value(.make, "")
        model = c.value(.model, "")
        year = c.value(.year, "")
        color = c.value(.color, "")
    }

    /// "2016 Honda Civic (car)".
    public var title: String {
        let parts = [year, make, model].map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? kind.title : parts.joined(separator: " ") + " (\(kind.title.lowercased()))"
    }
}

public enum RecoveryMethod: String, Codable, CaseIterable, Sendable {
    case digging, sand, tractionBoards, towStrap, kineticRope, winch, push, other

    public init(from decoder: Decoder) throws {
        self = RecoveryMethod(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    public var title: String {
        switch self {
        case .digging: return "Digging"
        case .sand: return "Sand"
        case .tractionBoards: return "Traction boards"
        case .towStrap: return "Tow strap"
        case .kineticRope: return "Kinetic rope"
        case .winch: return "Winch"
        case .push: return "Push"
        case .other: return "Other"
        }
    }

    public var systemImage: String {
        switch self {
        case .digging: return "hammer"
        case .sand: return "aqi.medium"
        case .tractionBoards: return "rectangle.split.3x1"
        case .towStrap: return "link"
        case .kineticRope: return "lasso"
        case .winch: return "gearshape.2"
        case .push: return "hand.raised"
        case .other: return "ellipsis.circle"
        }
    }
}

/// How many pulls a recovery put on one piece of gear.
public struct GearUse: Codable, Hashable, Sendable {
    public var gearID: String
    public var pulls: Int

    public init(gearID: String, pulls: Int) {
        self.gearID = gearID
        self.pulls = pulls
    }
}

/// One recovery: helping a stranded driver.
public struct RecoveryRecord: Codable, Hashable, Identifiable, Sendable {
    public enum Outcome: String, Codable, CaseIterable, Sendable {
        case ongoing, freed, calledTow, didNotPull, other

        public init(from decoder: Decoder) throws {
            self = Outcome(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var title: String {
            switch self {
            case .ongoing: return "In progress"
            case .freed: return "Freed"
            case .calledTow: return "Called a tow"
            case .didNotPull: return "Didn't pull (unsafe)"
            case .other: return "Other"
            }
        }
    }

    public var id: String
    public var start: Date
    public var end: Date?
    public var lat: Double?
    public var lon: Double?
    public var place: String
    public var vehicle: VehicleInfo
    public var methods: [RecoveryMethod]
    public var gearUse: [GearUse]
    public var outcome: Outcome
    public var people: Int?
    public var photos: [PhotoRef]
    public var notes: String
    /// The chase it happened on, if one was open.
    public var chaseID: String?

    public init(id: String = UUID().uuidString, start: Date, end: Date? = nil, lat: Double? = nil, lon: Double? = nil, place: String = "",
                vehicle: VehicleInfo = VehicleInfo(), methods: [RecoveryMethod] = [], gearUse: [GearUse] = [], outcome: Outcome = .ongoing,
                people: Int? = nil, photos: [PhotoRef] = [], notes: String = "", chaseID: String? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.lat = lat
        self.lon = lon
        self.place = place
        self.vehicle = vehicle
        self.methods = methods
        self.gearUse = gearUse
        self.outcome = outcome
        self.people = people
        self.photos = photos
        self.notes = notes
        self.chaseID = chaseID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        start = try c.decode(Date.self, forKey: .start)
        end = c.value(.end, nil)
        lat = c.value(.lat, nil)
        lon = c.value(.lon, nil)
        place = c.value(.place, "")
        vehicle = c.value(.vehicle, VehicleInfo())
        methods = c.value(.methods, [])
        gearUse = c.value(.gearUse, [])
        outcome = c.value(.outcome, .other)
        people = c.value(.people, nil)
        photos = c.value(.photos, [])
        notes = c.value(.notes, "")
        chaseID = c.value(.chaseID, nil)
    }

    public var isRunning: Bool { end == nil }

    public func durationSeconds(now: Date = Date()) -> Double { max(0, (end ?? now).timeIntervalSince(start)) }

    public func pulls(on gearID: String) -> Int { gearUse.filter { $0.gearID == gearID }.map(\.pulls).reduce(0, +) }
}

/// A rope, strap or other recovery gear, with its pull count.
public struct GearItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case kineticRope, towStrap, softShackle, dShackle, tractionBoards, other

        public init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }

        public var title: String {
            switch self {
            case .kineticRope: return "Kinetic rope"
            case .towStrap: return "Tow strap"
            case .softShackle: return "Soft shackle"
            case .dShackle: return "D-shackle"
            case .tractionBoards: return "Traction boards"
            case .other: return "Other"
            }
        }

        /// Gear whose pulls are counted.
        public var countsPulls: Bool { self == .kineticRope || self == .towStrap || self == .softShackle }
    }

    public var id: String
    public var kind: Kind
    public var name: String
    public var ratingLbs: Double?
    public var inServiceSince: Date?
    /// Pulls before it was added to the app.
    public var startingPulls: Int
    public var lastInspected: Date?
    /// Remind to inspect after this many pulls since the last inspection (0 = after every pull).
    public var inspectEveryPulls: Int
    /// …or after this many days since the last inspection (0 = no time limit).
    public var inspectEveryDays: Int
    /// Remind to think about replacing it after this many pulls in total (0 = no limit).
    public var replaceAfterPulls: Int
    /// …or after this many years in service (0 = no limit).
    public var replaceAfterYears: Double
    public var retired: Bool
    public var notes: String

    public init(id: String = UUID().uuidString, kind: Kind, name: String, ratingLbs: Double? = nil, inServiceSince: Date? = nil,
                startingPulls: Int = 0, lastInspected: Date? = nil, inspectEveryPulls: Int = 1, inspectEveryDays: Int = 90,
                replaceAfterPulls: Int = 0, replaceAfterYears: Double = 0, retired: Bool = false, notes: String = "") {
        self.id = id
        self.kind = kind
        self.name = name
        self.ratingLbs = ratingLbs
        self.inServiceSince = inServiceSince
        self.startingPulls = startingPulls
        self.lastInspected = lastInspected
        self.inspectEveryPulls = inspectEveryPulls
        self.inspectEveryDays = inspectEveryDays
        self.replaceAfterPulls = replaceAfterPulls
        self.replaceAfterYears = replaceAfterYears
        self.retired = retired
        self.notes = notes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, UUID().uuidString)
        kind = c.value(.kind, .other)
        name = c.value(.name, "Gear")
        ratingLbs = c.value(.ratingLbs, nil)
        inServiceSince = c.value(.inServiceSince, nil)
        startingPulls = c.value(.startingPulls, 0)
        lastInspected = c.value(.lastInspected, nil)
        inspectEveryPulls = c.value(.inspectEveryPulls, 1)
        inspectEveryDays = c.value(.inspectEveryDays, 90)
        replaceAfterPulls = c.value(.replaceAfterPulls, 0)
        replaceAfterYears = c.value(.replaceAfterYears, 0)
        retired = c.value(.retired, false)
        notes = c.value(.notes, "")
    }

    /// The owner's gear to start with (edit the details in the app).
    public static let starterKit: [GearItem] = [
        GearItem(kind: .kineticRope, name: "Kinetic rope (31,700 lb)", ratingLbs: 31_700, inspectEveryPulls: 1),
        GearItem(kind: .towStrap, name: "Tow strap", inspectEveryPulls: 1),
        GearItem(kind: .softShackle, name: "Soft shackles", inspectEveryPulls: 1),
    ]
}

/// Pull counts and inspection / replacement reminders.
public struct GearStatus: Hashable, Sendable {
    public var totalPulls: Int
    public var pullsSinceInspection: Int
    public var inspectDue: Bool
    public var replaceDue: Bool
    public var reasons: [String]

    public init(gear: GearItem, recoveries: [RecoveryRecord], now: Date = Date()) {
        let uses = recoveries.map { ($0.start, $0.pulls(on: gear.id)) }.filter { $0.1 > 0 }
        totalPulls = gear.startingPulls + uses.map(\.1).reduce(0, +)
        let since = gear.lastInspected
        pullsSinceInspection = uses.filter { since == nil || $0.0 > since! }.map(\.1).reduce(0, +)
            + (since == nil ? gear.startingPulls : 0)
        var reasons: [String] = []
        var inspect = false
        if pullsSinceInspection > 0, pullsSinceInspection >= max(1, gear.inspectEveryPulls) {
            inspect = true
            reasons.append("\(pullsSinceInspection) pull\(pullsSinceInspection == 1 ? "" : "s") since it was last inspected")
        }
        if gear.inspectEveryDays > 0 {
            if let last = since {
                let days = now.timeIntervalSince(last) / 86_400
                if days >= Double(gear.inspectEveryDays) { inspect = true; reasons.append("last inspected \(Int(days)) days ago") }
            } else if totalPulls > 0 || gear.inServiceSince != nil {
                inspect = true
                reasons.append("never inspected in the app")
            }
        }
        var replace = false
        if gear.replaceAfterPulls > 0, totalPulls >= gear.replaceAfterPulls {
            replace = true
            reasons.append("\(totalPulls) pulls in total (your limit is \(gear.replaceAfterPulls))")
        }
        if gear.replaceAfterYears > 0, let s = gear.inServiceSince {
            let years = now.timeIntervalSince(s) / (365.25 * 86_400)
            if years >= gear.replaceAfterYears { replace = true; reasons.append(String(format: "in service %.1f years", years)) }
        }
        inspectDue = inspect && !gear.retired
        replaceDue = replace && !gear.retired
        self.reasons = reasons
    }
}
