import Foundation

/// What the home screen widget shows: nearest alert, sunset and the next ping. The app writes it to the shared App
/// Group folder (when the sideloader set one up) every time it changes; the widget reads it. Foundation only, so the
/// widget extension can use it without the radio engine.
public struct RadioSnapshot: Codable, Hashable, Sendable {
    public static let fileName = "radio-snapshot.json"

    public var updated: Date
    public var monitoring: Bool
    public var profileName: String
    public var nearestAlert: SnapshotAlert?
    /// Active alerts in range.
    public var alertCount: Int
    public var sunset: Date?
    public var sunrise: Date?
    public var nextPing: SnapshotPing?
    public var lastMessage: SnapshotPing?
    /// Quiet hours are on until this time.
    public var quietUntil: Date?

    public init(updated: Date, monitoring: Bool, profileName: String, nearestAlert: SnapshotAlert? = nil, alertCount: Int = 0,
                sunset: Date? = nil, sunrise: Date? = nil, nextPing: SnapshotPing? = nil, lastMessage: SnapshotPing? = nil,
                quietUntil: Date? = nil) {
        self.updated = updated
        self.monitoring = monitoring
        self.profileName = profileName
        self.nearestAlert = nearestAlert
        self.alertCount = alertCount
        self.sunset = sunset
        self.sunrise = sunrise
        self.nextPing = nextPing
        self.lastMessage = lastMessage
        self.quietUntil = quietUntil
    }

    public static func decode(_ data: Data) -> RadioSnapshot? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return try? d.decode(RadioSnapshot.self, from: data)
    }

    public func encoded() -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return try? e.encode(self)
    }

    /// "Updated 5 min ago" style age, for the widget's footer.
    public func isStale(now: Date, maxMinutes: Double = 30) -> Bool { now.timeIntervalSince(updated) > maxMinutes * 60 }
}

public struct SnapshotAlert: Codable, Hashable, Sendable {
    /// "Tornado Warning"
    public var title: String
    /// "6 mi NW · ahead-left" / "Your location"
    public var detail: String
    public var ends: Date?
    /// Hex color for the alert type ("#FF0000").
    public var colorHex: String
    public var inside: Bool

    public init(title: String, detail: String, ends: Date? = nil, colorHex: String = "#FF9500", inside: Bool = false) {
        self.title = title
        self.detail = detail
        self.ends = ends
        self.colorHex = colorHex
        self.inside = inside
    }
}

/// Something the radio said or will say.
public struct SnapshotPing: Codable, Hashable, Sendable {
    public var title: String
    public var date: Date

    public init(title: String, date: Date) {
        self.title = title
        self.date = date
    }

    /// The soonest ping still in the future.
    public static func next(_ candidates: [SnapshotPing], after now: Date) -> SnapshotPing? {
        candidates.filter { $0.date > now }.min { $0.date < $1.date }
    }
}
