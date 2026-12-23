import Foundation
import StormRadioCore

/// Where the hazards think you are, and whether that can be trusted. iOS keeps handing out the last position it had, at
/// any age, and without one the app falls back to the radio's listening point. Neither may pass for "where you are".
public struct HazardPosition: Equatable, Sendable {
    public var point: GeoPoint
    /// When iOS measured it. Nil = not measured: it's the radio's listening point.
    public var measured: Date?
    public var accuracyMiles: Double

    public init(point: GeoPoint, measured: Date?, accuracyMiles: Double = 0) {
        self.point = point; self.measured = measured; self.accuracyMiles = accuracyMiles
    }

    public static let currentSeconds: TimeInterval = 300

    public func age(_ now: Date) -> TimeInterval? { measured.map { max(0, now.timeIntervalSince($0)) } }

    /// Measured in the last 5 minutes and not off by miles (Precise Location off).
    public func isCurrent(_ now: Date) -> Bool {
        guard let a = age(now) else { return false }
        return a <= Self.currentSeconds && accuracyMiles <= 1
    }

    /// How far you may be from `point` by now, at 80 mph. Nil = anywhere.
    public func reachMiles(_ now: Date) -> Double? {
        guard let a = age(now), a <= 3 * 3600 else { return nil }
        return isCurrent(now) ? 0 : accuracyMiles + a / 3600 * 80
    }

    /// States to check: near you, and near anywhere you could have driven since the position was measured. All six when
    /// that could be anywhere.
    public static func states(_ p: HazardPosition?, miles: Double = 120, now: Date) -> [HazardState] {
        guard let p, let reach = p.reachMiles(now) else { return HazardState.allCases }
        return HazardState.near(p.point, miles: miles + reach)
    }

    /// Bridges with likely ice are drawn this far around the position (there are 60,000, so not everywhere).
    func bridgeMiles(_ now: Date) -> Double { min(60, 25 + (reachMiles(now) ?? 35)) }

    // MARK: Words

    /// "3:10 PM", with the day when it wasn't today.
    static func clock(_ t: Date, now: Date, zone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = cal.isDate(t, inSameDayAs: now) ? "h:mm a" : "h:mm a 'on' MMM d"
        return f.string(from: t)
    }

    /// The line above the list of places to stop.
    public func listText(now: Date, zone: TimeZone = .current) -> String {
        guard let t = measured, let a = age(now) else { return "This list is for the radio's listening point, not your GPS. You may be somewhere else." }
        if a > Self.currentSeconds { return "This list is for where you were at \(Self.clock(t, now: now, zone: zone)) (\(HazardWords.ago(a))), not where you are now." }
        if accuracyMiles > 1 { return "From your position \(HazardWords.ago(a)), but it's only good to about \(Int(accuracyMiles.rounded(.up))) miles." }
        return "From your position \(HazardWords.ago(a))"
    }

    /// For the hazards page and the map banner. Nil when the position is current.
    public static func problemText(_ p: HazardPosition?, now: Date, zone: TimeZone = .current) -> String? {
        guard let p else { return "Your position isn't known. Ice on bridges and places to stop near you can't be shown." }
        guard !p.isCurrent(now) else { return nil }
        guard let t = p.measured, let a = p.age(now) else { return "No GPS position. Ice on bridges and places to stop are shown around the radio's listening point, not around you." }
        if a > currentSeconds { return "Your position is from \(clock(t, now: now, zone: zone)) (\(HazardWords.ago(a))). Ice on bridges and places to stop are shown around there, not around you now." }
        return "Your position is only good to about \(Int(p.accuracyMiles.rounded(.up))) miles, so ice on bridges and places to stop near you may be off."
    }

    /// Mud, low water and heavy rain are only checked around the position. Nil when it's current.
    public func groundText(now: Date, zone: TimeZone = .current) -> String? {
        guard !isCurrent(now) else { return nil }
        guard let t = measured, let a = age(now) else { return "No GPS position. Mud, flooding and heavy rain are checked around the radio's listening point, not around you." }
        if a > Self.currentSeconds { return "Your position is from \(Self.clock(t, now: now, zone: zone)) (\(HazardWords.ago(a))). Mud, flooding and heavy rain are checked around there, not around you now." }
        return nil
    }

    /// "12 mi SW", and what it's measured from. For cards on the map.
    func distanceRow(to p: GeoPoint, now: Date, zone: TimeZone = .current) -> (label: String, value: String) {
        let d = Geo.distanceMiles(point, p)
        let value = d < 1 ? "Less than a mile" : "\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: point, to: p)))"
        guard let t = measured else { return ("From the radio's listening point", value) }
        return (isCurrent(now) || (age(now) ?? 0) <= Self.currentSeconds ? "From you" : "From where you were at \(Self.clock(t, now: now, zone: zone))", value)
    }
}
