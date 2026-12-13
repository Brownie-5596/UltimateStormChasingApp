import Foundation
import StormRadioCore

/// Turns a new-type message into an `Announcement` following the profile's rule for that type, the same way the
/// radio applies `ProductRule`s to warnings: on/off, mode, sound, distance, priority, interrupt and notification.
public struct RadioPlusAnnouncer: Sendable {
    public var kind: RadioPlusKind
    public var rule: ProductRule

    public init(kind: RadioPlusKind, rule: ProductRule) {
        self.kind = kind
        self.rule = rule
    }

    public init(kind: RadioPlusKind, settings: RadioPlusSettings, profileID: String) {
        self.init(kind: kind, rule: settings.rule(kind, profileID: profileID))
    }

    /// Is the type on at all?
    public var isOn: Bool { rule.enabled && rule.mode != .off }

    /// Within the rule's distance? (0 = any distance; nil miles = unknown, allowed.)
    public func inRange(_ miles: Double?) -> Bool {
        guard kind.distanceLabel != nil, rule.maxDistanceMiles > 0, let m = miles else { return true }
        return m <= rule.maxDistanceMiles
    }

    public func make(id: String = UUID().uuidString, date: Date, title: String, spoken: String, detail: String = "",
                     point: GeoPoint? = nil, miles: Double? = nil, link: URL? = nil, postNotifications: Bool = true) -> Announcement? {
        guard isOn, inRange(miles) else { return nil }
        return Announcement(id: id, date: date, category: kind.category, title: title, spokenText: spoken,
                            detailText: detail.isEmpty ? spoken : detail, mode: rule.mode, tone: rule.tone,
                            priority: min(max(1, rule.priority), kind.maxPriority),
                            canInterrupt: kind.canEverInterrupt && rule.canInterrupt,
                            notify: postNotifications && rule.notify && rule.mode != .off, link: link, kind: kind.rawValue,
                            point: point)
    }

    /// Re-applies the rule to an announcement another module already built (driving alerts, fatigue, local reports).
    public func apply(to a: Announcement, you: GeoPoint?) -> Announcement? {
        guard isOn else { return nil }
        if let p = a.point, let y = you, !inRange(Geo.distanceMiles(p, y)) { return nil }
        var out = a
        out.category = kind.category
        out.mode = rule.mode
        out.tone = rule.tone
        out.priority = min(max(1, rule.priority), kind.maxPriority)
        out.canInterrupt = kind.canEverInterrupt && rule.canInterrupt
        out.notify = a.notify && rule.notify
        return out
    }
}

/// Recognizes announcements that other modules send straight to the speech queue, so they get their spec 12 type
/// (and its settings) without those modules changing:
/// - driving alerts from the map (`DrivingAlertMonitor`: system, soft blip, priority 2, no notification, no kind),
///   or anything with `kind: "driving"`;
/// - fatigue checks from the chase log (`kind: "chaselog"`, title "Fatigue check"), or `kind: "fatigue"`;
/// - urgent local reports from Feed › Local (`kind: "Local report"`), or `kind: "localReport"`.
/// New code should simply send `category: .driving` / `.fatigue` / `.localReport` (see docs/ARCHITECTURE.md).
public enum RadioPlusRetagger {
    public static func kind(of a: Announcement) -> RadioPlusKind? {
        if let k = RadioPlusKind(category: a.category) { return k }
        switch a.kind {
        case "driving": return .driving
        case "fatigue": return .fatigue
        case "localReport", "Local report": return .localReport
        case "chaselog" where a.title == "Fatigue check": return .fatigue
        default: break
        }
        if a.category == .system, a.kind == nil, a.tone == .blip, a.priority == 2, !a.notify, a.mode == .toneThenSpeak {
            return .driving
        }
        return nil
    }

    /// The announcement as it should be played, or nil to drop it. Untouched when it isn't one of ours, or when it
    /// already carries one of the new categories (the rule was applied when it was made).
    public static func route(_ a: Announcement, settings: RadioPlusSettings, profileID: String, you: GeoPoint?) -> Announcement? {
        guard let k = kind(of: a) else { return a }
        if RadioPlusKind(category: a.category) != nil { return a }
        return RadioPlusAnnouncer(kind: k, settings: settings, profileID: profileID).apply(to: a, you: you)
    }
}
