import Foundation
import StormRadioCore

/// Where "you are" comes from, in plain words (spec 20): "GPS, ±5 m", "Wi-Fi estimate, ±80 m, 20 s ago",
/// "No position yet". Shown on the Map and on Chase › My chase.
public enum LivePosition {
    /// What made the fix. A Wi-Fi iPad has no GPS chip: without a GPS receiver its fixes come from nearby Wi-Fi networks.
    public enum Source: Equatable, Sendable {
        /// An external GPS receiver (or CarPlay-style accessory).
        case receiver
        /// The device's own GPS (iPhone, cellular iPad).
        case gps
        /// Estimated from Wi-Fi networks (or cell towers).
        case estimate
    }

    /// Accuracy (meters) at or below which a fix without an accessory is taken to be GPS.
    public static let gpsAccuracyMeters = 25.0

    public static func source(accuracy: Double, fromAccessory: Bool) -> Source {
        if fromAccessory { return .receiver }
        return accuracy <= gpsAccuracyMeters ? .gps : .estimate
    }

    /// One line: "GPS, ±5 m", "Wi-Fi estimate, ±80 m, 20 s ago". Nil accuracy = no position.
    public static func describe(accuracy: Double?, fromAccessory: Bool = false, ageSeconds: Double = 0) -> String {
        guard let accuracy, accuracy >= 0 else { return "No position yet" }
        let name: String
        switch source(accuracy: accuracy, fromAccessory: fromAccessory) {
        case .receiver: name = "GPS receiver"
        case .gps: name = "GPS"
        case .estimate: name = "Wi-Fi estimate"
        }
        var parts = [name, "±\(meters(accuracy))"]
        if let age = ageText(ageSeconds) { parts.append(age) }
        return parts.joined(separator: ", ")
    }

    /// "±5 m", "±1.2 km".
    static func meters(_ m: Double) -> String {
        if m >= 1000 { return String(format: "%.1f km", m / 1000) }
        if m >= 100 { return "\(Int((m / 10).rounded()) * 10) m" }
        return "\(max(1, Int(m.rounded()))) m"
    }

    /// Nil when fresh (under 10 s); "20 s ago", "3 min ago", "2 hr ago".
    static func ageText(_ s: Double) -> String? {
        guard s >= 10 else { return nil }
        if s < 60 { return "\(Int(s)) s ago" }
        if s < 3600 { return "\(Int(s / 60)) min ago" }
        return "\(Int(s / 3600)) hr ago"
    }

    /// What to do when iOS gives only an approximate position.
    public static let preciseOffHelp = "Precise Location is off for this app, so your position is only approximate (a few miles). "
        + "To turn it on: Settings app › Privacy & Security › Location Services › Ultimate Chase › Precise Location."

    public static let deniedHelp = "Location is off for this app. To turn it on: Settings app › Privacy & Security › "
        + "Location Services › Ultimate Chase › While Using the App."
}

/// Your live position, for layers whose cards say how far away something is ("12 mi SW of you"). The app keeps it up
/// to date (spec 20: the iPad's live position whenever iOS has one). Safe from any thread.
public final class MapYou: @unchecked Sendable {
    public static let shared = MapYou()
    private let lock = NSLock()
    private var _point: GeoPoint?

    public init() {}

    public var point: GeoPoint? {
        get { lock.lock(); defer { lock.unlock() }; return _point }
        set { lock.lock(); _point = newValue; lock.unlock() }
    }

    /// "12 mi SW of you", "here", or nil when there's no position.
    public func distanceText(to p: GeoPoint) -> String? {
        guard let you = point else { return nil }
        let d = Geo.distanceMiles(you, p)
        if d < 1 { return "Less than a mile from you" }
        return "\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: you, to: p))) of you"
    }
}
