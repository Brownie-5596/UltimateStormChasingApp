import Foundation
import StormRadioCore
import MapToolsCore

/// Decides when to say "Stay out" out loud: once per storm, when it turns to "Stay out" while you're near or inside.
/// Old data and a real danger count separately, so "the data is old" never uses up the tornado one.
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
        var level: CoreVerdict.Level
        var saidDanger = false
        var saidData = false
        var at: Date
    }
    var seen: [String: Seen] = [:]

    public init() {}

    /// `ids`: this storm's number now and in earlier scans, newest first. `opened`: you looked at its card.
    /// True = say it now.
    public mutating func update(ids: [String], verdict: CoreVerdict, place: Place, opened: Bool, now: Date) -> Bool {
        guard let id = ids.first else { return false }
        seen = seen.filter { now.timeIntervalSince($0.value.at) < 2 * 3600 }
        let old = ids.compactMap { seen[$0] }.first
        var s = old ?? Seen(level: verdict.level, at: now)
        let turned = old.map { $0.level != .stayOut } ?? false
        s.level = verdict.level
        s.at = now
        defer { seen[id] = s }
        guard verdict.level == .stayOut else { return false }
        // It turned while you were far away: still new to you when you get near it.
        guard place != .far else { if turned { s.level = .high }; return false }
        guard turned || place == .inside || opened else { return false }
        let danger = verdict.reasons.contains { $0.level == .stayOut && $0.kind != .data }
        if danger ? s.saidDanger : (s.saidData || s.saidDanger) { return false }
        if danger { s.saidDanger = true } else { s.saidData = true }
        return true
    }

    // MARK: Words

    /// "Core check. Stay out of the storm 4 miles west. It has a tornado warning, and radar estimates 2 inch hail. …"
    public static func spoken(_ v: CoreVerdict, place: Place, miles: Double, bearing: Double, escape: EscapeCheck?) -> String {
        var s = ["Core check"]
        let old = !v.reasons.contains { $0.level == .stayOut && $0.kind != .data }
        switch place {
        case .inside: s.append(old ? "Treat the storm core you're in as stay out" : "You're in a storm core that is now stay out")
        default: s.append("Stay out of the storm \(Spoken.distance(miles)) to the \(Compass.name(for: bearing))")
        }
        // The storm first, then the road, then the data; two are enough to hear while driving.
        let order: [CoreVerdict.Reason.Kind] = [.storm, .road, .data]
        let worst = v.reasons.filter { $0.level == .stayOut }.sorted { (order.firstIndex(of: $0.kind)!, rank($0.id)) < (order.firstIndex(of: $1.kind)!, rank($1.id)) }
        if !worst.isEmpty { s.append(Spoken.capitalizeFirst(Spoken.list(worst.prefix(2).map(\.spoken)))) }
        s.append(wayOut(escape))
        return Spoken.joinSentences(s)
    }

    private static func rank(_ id: String) -> Int {
        let order = ["tornado", "report.tornado", "tornado.path", "rotation", "rotation.next", "tornado.possible", "flood", "hail", "report.hail", "hail.warned"]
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
