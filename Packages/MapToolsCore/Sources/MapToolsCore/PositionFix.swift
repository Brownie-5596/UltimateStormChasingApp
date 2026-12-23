import Foundation
import StormRadioCore

/// Where your device says you are, and whether that's good enough to start a route from. Only a real fix counts: never
/// the radio's listening point or a place picked on a map.
public struct PositionFix: Hashable, Sendable {
    public var point: GeoPoint
    public var time: Date
    /// You're most likely within this many meters.
    public var accuracyMeters: Double
    /// Nil when the device didn't say. Then you may have been moving.
    public var speedMPH: Double?

    /// Nil for a negative accuracy: that's how a device says it doesn't know where it is.
    public init?(point: GeoPoint, time: Date, accuracyMeters: Double, speedMPH: Double? = nil) {
        guard accuracyMeters >= 0 else { return nil }
        self.point = point
        self.time = time
        self.accuracyMeters = accuracyMeters
        self.speedMPH = speedMPH.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// Older than this while moving, it's not where you are.
    public static let freshFor: TimeInterval = 60
    /// Standing still, a device sends nothing new, so the last fix counts longer.
    public static let parkedFor: TimeInterval = 15 * 60
    /// Worse than this, nobody can say which road you're on.
    public static let worstMeters = 200.0

    public func age(now: Date) -> TimeInterval { max(0, now.timeIntervalSince(time)) }
    private var parked: Bool { speedMPH.map { $0 < 3 } ?? false }

    /// Why no route can start from it, or nil.
    public func problem(now: Date) -> String? {
        let a = age(now: now)
        if a > Self.freshFor, !parked { return "Your position is from \(RouteWords.ago(a)), and you may have moved since." }
        if a > Self.parkedFor { return "Your position is from \(RouteWords.ago(a))." }
        if accuracyMeters > Self.worstMeters { return "Your position is only known to within \(RouteWords.miles(accuracyMeters / 1609.344))." }
        return nil
    }

    /// Good enough, but something to know.
    public func notes(now: Date) -> [String] {
        var out: [String] = []
        let a = age(now: now)
        if a > Self.freshFor { out.append("Your position is from \(RouteWords.ago(a)), when you were standing still. If you've moved since, wait for a new one.") }
        if accuracyMeters > 40 { out.append("Your position is only good to about \(Int((accuracyMeters * 3.28084 / 50).rounded(.up) * 50)) feet. Check that you're on the road each route starts on.") }
        return out
    }

    /// What to say when there's no fix at all.
    public static let missing = "No position from this device yet, so no route can start from where you are."
}
