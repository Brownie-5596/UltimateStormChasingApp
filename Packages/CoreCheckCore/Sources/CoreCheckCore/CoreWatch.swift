import Foundation
import StormRadioCore
import MapToolsCore

/// Decides when to say "Stay out" out loud, while you're near or inside a storm. Every danger is said once for each storm,
/// whatever was said before it. Missing or old data is said once, and only when no danger was.
public struct CoreWatch: Codable, Hashable, Sendable {
    public enum Place: Hashable, Sendable {
        case inside, near, far

        /// Near: within 5 miles of the core, or your road meets it within 10 minutes.
        public init(milesFromCore: Double, drive: CoreDrive?) {
            if milesFromCore <= 0 || drive?.meeting == .inside { self = .inside }
            else if milesFromCore <= 5 || (drive?.enter.map { $0.seconds <= 600 } ?? false) { self = .near }
            else { self = .far }
        }
    }

    struct Seen: Codable, Hashable, Sendable {
        /// The dangers that were said.
        var said: Set<String> = []
        var saidData = false
        /// Reasons that were never heard to the end, and when they may be said again.
        var again: [String: Date] = [:]
        /// It was less than "Stay out" at some time.
        var wasLess = false
        var at: Date
    }
    var seen: [String: Seen] = [:]

    public init() {}

    /// `ids`: this storm's number now and in earlier scans, newest first. `opened`: you looked at its card.
    /// The reasons to say now, or none.
    public mutating func update(ids: [String], verdict: CoreVerdict, place: Place, opened: Bool, now: Date) -> [String] {
        guard let id = ids.first else { return [] }
        seen = seen.filter { now.timeIntervalSince($0.value.at) < 2 * 3600 }
        var s = ids.compactMap { seen[$0] }.first ?? Seen(at: now)
        s.at = now
        for (k, t) in s.again where t <= now {
            s.again[k] = nil
            // Missing data only has the one flag.
            if s.said.remove(k) == nil { s.saidData = false }
        }
        if verdict.level != .stayOut { s.wasLess = true }
        defer { seen[id] = s }
        guard place != .far else { return [] }
        let out = verdict.reasons.filter { $0.level == .stayOut }
        let danger = out.filter { $0.kind != .data }.map(\.id).filter { !s.said.contains($0) }
        if !danger.isEmpty { s.said.formUnion(danger); return danger }
        guard !out.isEmpty, s.said.isEmpty, !s.saidData, s.wasLess || place == .inside || opened else { return [] }
        s.saidData = true
        return out.map(\.id)
    }

    /// These were never said to the end: they count as new again from `from` on.
    public mutating func notSaid(ids: [String], reasons: [String], from: Date) {
        guard let id = ids.first(where: { seen[$0] != nil }) else { return }
        for r in reasons { seen[id]?.again[r] = from }
    }

    // MARK: Words

    public static let gone = "Core check. The storm you had open is gone from the radar data. It may have merged with another storm, split, or died. Stay out until you've picked a storm again."

    /// It can't watch without a position.
    public static let stopped = "Core check. I haven't had a new position for 15 minutes, so I've stopped watching the storms around you. I'll start again when there is one."

    /// "Core check. Stay out of the storm 4 miles west. It has a tornado warning, and radar estimates 2 inch hail. …"
    /// `new`: what to say first. `position`: whether it's good enough for directions. `short`: no way out, for when the
    /// longer one kept being cut off.
    public static func spoken(_ v: CoreVerdict, new: [String] = [], place: Place, miles: Double, bearing: Double, escape: EscapeCheck?, position: CorePosition = .good, short: Bool = false) -> String {
        var s = ["Core check"]
        let onlyData = !v.reasons.contains { $0.level == .stayOut && $0.kind != .data }
        if case .old(let old) = position {
            s.append(miles <= 0 ? "Stay out of the storm at the place you were \(ago(old))" : "Stay out of the storm \(Spoken.distance(miles)) to the \(Compass.name(for: bearing)) of where you were \(ago(old))")
        } else if case .rough = position {
            s.append(miles <= 0 ? "Stay out of the storm around where you are" : "Stay out of the storm roughly \(Spoken.distance(miles)) to the \(Compass.name(for: bearing))")
        } else if place == .inside {
            s.append(onlyData ? "Treat the storm core you're in as stay out" : "You're in a storm core that is now stay out")
        } else { s.append("Stay out of the storm \(Spoken.distance(miles)) to the \(Compass.name(for: bearing))") }
        // What's new first, then the storm, the road and the data; two are enough to hear while driving.
        let order: [CoreVerdict.Reason.Kind] = [.storm, .road, .data]
        func key(_ r: CoreVerdict.Reason) -> (Int, Int, Int) { (new.contains(r.id) ? 0 : 1, order.firstIndex(of: r.kind)!, rank(r.id)) }
        let worst = v.reasons.filter { $0.level == .stayOut }.sorted { key($0) < key($1) }
        let say = worst.prefix(2), others = say.filter { isOther($0.id) }
        if others.isEmpty || others.count == say.count {
            if !say.isEmpty { s.append(Spoken.capitalizeFirst(Spoken.list(say.map(\.spoken)))) }
        } else {
            // Two storms: this one first, each by name, in its own sentence.
            for r in say.filter({ !isOther($0.id) }) { s.append(Spoken.capitalizeFirst(r.kind == .storm && r.id != "night" ? CoreVerdict.named(r.spoken, "this storm") : r.spoken)) }
            for r in others { s.append(Spoken.capitalizeFirst(r.spoken)) }
        }
        if short { return Spoken.joinSentences(s) }
        switch position {
        case .good: s.append(wayOut(escape))
        case .old: s.append("Your position is too old to give a way out. Turn away from the storm if you can")
        case .rough(let m): s.append("Your position is only good to within about \(m < 0.75 ? "half a mile" : Spoken.distance(m)), too rough to give a way out. Turn away from the storm if you can")
        case .missing: s.append("Without your position there's no way out to give. Turn away from the storm if you can")
        }
        return Spoken.joinSentences(s)
    }

    private static func isOther(_ id: String) -> Bool { id.hasPrefix("next.") || id.hasSuffix(".path") }

    private static func ago(_ t: TimeInterval) -> String { "\(Spoken.duration(minutes: max(1, Int((t / 60).rounded())))) ago" }

    private static func rank(_ id: String) -> Int {
        let order = ["tornado", "report.tornado", "tornado.path", "next.tornado", "next.report.tornado", "rotation", "next.rotation", "tornado.possible", "flood", "hail", "report.hail",
                     "hail.growing", "hail.warned", "next.hail", "next.report.hail", "next.hail.growing"]
        return order.firstIndex(of: id) ?? order.count
    }

    /// The first way out the escape check found, as something to do now.
    static func wayOut(_ e: EscapeCheck?) -> String {
        guard let e else { return "The way out couldn't be worked out. Turn away from the storm if you can" }
        if case .noWayOut = e.outcome { return EscapeCheck.shelter }
        guard let o = e.options.first else { return "The way out couldn't be worked out. Turn away from the storm if you can" }
        let legs = o.route.legs
        guard let first = legs.first(where: { $0.miles >= 0.3 }) ?? legs.first else { return "Turn away from the storm if you can" }
        var t = "The quickest way out it found starts \(Compass.name(for: first.heading)) on \(roadName(first.road))"
        if let second = legs.drop(while: { $0.id <= first.id }).first(where: { $0.miles >= 0.3 && $0.road != first.road }) {
            t += ", then \(Compass.name(for: second.heading)) on \(roadName(second.road))"
        }
        t += ", about \(Spoken.duration(minutes: max(1, Int((o.route.seconds / 60).rounded(.up)))))"
        return e.notChecked.isEmpty ? t : t + ". Closed or flooded roads weren't all checked"
    }

    /// "US 81" → "U S 81", "I 29;US 81" → "Interstate 29".
    static func roadName(_ s: String) -> String {
        let one = s.split(separator: "/").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? s
        let words = one.split(separator: " ").map(String.init)
        guard words.count >= 2, words[1].first?.isNumber == true else { return one.first?.isUppercase == true ? one : "the \(one)" }
        switch words[0] {
        case "US": return "U S " + words.dropFirst().joined(separator: " ")
        case "I": return "Interstate " + words.dropFirst().joined(separator: " ")
        case let st where st.count == 2 && st == st.uppercased(): return "Highway " + words.dropFirst().joined(separator: " ")
        default: return one
        }
    }
}

/// Whether you're moving. Without a known speed you count as moving: it only says parked when that was measured.
public enum CoreMotion: Hashable, Sendable {
    case moving, parked, unknown

    /// With 0 mph and nothing newer for this long, you may have driven off since.
    public static let parkedFor: TimeInterval = 90

    /// `fixes`: this device's positions of the last minutes, oldest first.
    public static func state(_ fixes: [PositionFix], now: Date) -> CoreMotion {
        guard let last = fixes.last else { return .unknown }
        let age = last.age(now: now)
        if let v = last.speedMPH { return v >= 5 ? (age <= PositionFix.freshFor ? .moving : .unknown) : age <= parkedFor ? (v < 3 ? .parked : .moving) : .unknown }
        // No speed (iPads without GPS often don't give one): from the positions themselves.
        guard age <= PositionFix.freshFor * 2, last.accuracyMeters <= 100 else { return .unknown }
        let recent = fixes.filter { last.time.timeIntervalSince($0.time) <= 300 && $0.accuracyMeters <= 100 }
        guard let first = recent.first, last.time.timeIntervalSince(first.time) >= 90, recent.count >= 3 else { return .unknown }
        let far = recent.map { Geo.distanceMiles($0.point, last.point) * 1609.344 }.max() ?? .infinity
        return far <= 60 ? .parked : .moving
    }
}

/// Whether your position is good enough for the road you're on and a way out. Stricter than the ways out and the places to
/// stop, because this speaks without being asked.
public enum CorePosition: Hashable, Sendable {
    case good, missing
    case old(TimeInterval)
    /// New enough, but only known to within this many miles.
    case rough(Double)

    public static func of(_ fix: PositionFix?, now: Date) -> CorePosition {
        guard let fix else { return .missing }
        let age = fix.age(now: now), still = fix.speedMPH.map { $0 < 3 } ?? false
        if age > (still ? CoreMotion.parkedFor : PositionFix.freshFor) { return .old(age) }
        return fix.accuracyMeters > PositionFix.worstMeters ? .rough(fix.accuracyMeters / 1609.344) : .good
    }

    /// Why it can't be used, for the card. Nil when it can.
    public var problem: String? {
        switch self {
        case .good: return nil
        case .missing: return "No position from this device yet."
        case .old(let t): return "Your position is from \(RouteWords.ago(t)), and no new one came."
        case .rough(let m): return "Your position is only known to within \(RouteWords.miles(m))."
        }
    }
}

/// Says once that the watch stopped because your position is gone. Ready again after a new position.
public struct CoreLostPosition: Hashable, Sendable {
    /// An older position can't tell which storms are near.
    public static let after: TimeInterval = 900
    var said = false
    public init() {}

    /// `age`: how old your last position is (nil = none). `storms`: there may be some around you.
    public mutating func say(age: TimeInterval?, storms: Bool) -> Bool {
        if let age, age <= Self.after { said = false; return false }
        guard storms, !said else { return false }
        said = true
        return true
    }
}

/// One spoken message while it waits or starts over. Everything else on the radio goes first, so its numbers are worked out
/// again right before it starts, and it doesn't start over forever.
public struct CoreTalk: Hashable, Sendable {
    public enum Step: Hashable, Sendable { case say, refresh, giveUp }
    /// Seconds its distance and way out may be old when it starts.
    public static let fresh: TimeInterval = 10
    /// It gives up this long after it was first wanted, or after this many starts. The watch then looks again.
    public static let lasts: TimeInterval = 600, most = 6
    /// Cut off this often, it leaves out the way out.
    static let long = 2

    public let first: Date
    /// No numbers in it: nothing to refresh.
    let fixed: Bool
    var made: Date, madeShort = false, starts = 0
    /// How often the radio had been stopped when this was wanted.
    let stops: Int

    public init(now: Date, fixed: Bool = false, stops: Int = 0) { first = now; made = now; self.fixed = fixed; self.stops = stops }

    /// Asked right before anything goes to the voice: a Stop since it was wanted, a snooze or the switch turned off always win.
    public func isWanted(stops now: Int, on: Bool, snoozed: Bool) -> Bool { now == stops && on && !snoozed }

    public var short: Bool { !fixed && starts >= Self.long }

    /// It's its turn.
    public mutating func start(_ now: Date) -> Step {
        if now.timeIntervalSince(first) > Self.lasts || starts >= Self.most { return .giveUp }
        if !fixed, now.timeIntervalSince(made) > Self.fresh || short != madeShort { return .refresh }
        starts += 1
        return .say
    }

    /// Its words were worked out again.
    public mutating func refreshed(_ now: Date) { made = now; madeShort = short }
}
