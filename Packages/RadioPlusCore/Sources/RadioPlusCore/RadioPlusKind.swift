import Foundation
import StormRadioCore

/// The new announcement types spec 12 adds to the radio. Each has a `ProductRule` per radio profile (on/off, mode,
/// sound, distance, priority, interrupt, notification), like the radio's warning types.
public enum RadioPlusKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case stormTrack, blowingSnow, firstStorm, lightning, driving, fatigue, localReport

    public var id: String { rawValue }

    /// The feed category (spec 12 hook in StormRadioCore's `AnnouncementCategory`).
    public var category: AnnouncementCategory {
        switch self {
        case .stormTrack: return .stormTrack
        case .blowingSnow: return .blowingSnow
        case .firstStorm: return .stormInitiation
        case .lightning: return .lightning
        case .driving: return .driving
        case .fatigue: return .fatigue
        case .localReport: return .localReport
        }
    }

    public init?(category: AnnouncementCategory) {
        guard let k = RadioPlusKind.allCases.first(where: { $0.category == category }) else { return nil }
        self = k
    }

    public var title: String {
        switch self {
        case .stormTrack: return "Storm headed your way (radar)"
        case .blowingSnow: return "Ground blizzard / blowing snow"
        case .firstStorm: return "First storm going up"
        case .lightning: return "Close lightning"
        case .driving: return "Driving alerts"
        case .fatigue: return "Fatigue reminders"
        case .localReport: return "Urgent local reports"
        }
    }

    public var systemImage: String {
        switch self {
        case .stormTrack: return "arrow.right.to.line.compact"
        case .blowingSnow: return "wind.snow"
        case .firstStorm: return "cloud.bolt"
        case .lightning: return "bolt.fill"
        case .driving: return "car.fill"
        case .fatigue: return "bed.double"
        case .localReport: return "megaphone"
        }
    }

    /// Plain-language explanation for the settings page.
    public var explanation: String {
        switch self {
        case .stormTrack:
            return "Radar storm cells (NOAA ProbSevere) whose track reaches you, with an arrival time. Said as a radar estimate. Storms already inside a tornado or severe thunderstorm warning are left to the warning's own path alerts."
        case .blowingSnow:
            return "Nearby weather stations reporting low visibility with strong gusts or blowing snow, and the Winter Storm Severity Index showing blowing snow impacts where you are. The N W S has no separate ground blizzard alert."
        case .firstStorm:
            return "The first storm near your target after a quiet spell: from the background engine's storm detector when it runs, otherwise the first radar storm object (said as \"first echo\")."
        case .lightning:
            return "Lightning near you from the background engine (GOES lightning mapper, good to a few miles). Without the engine, storms with lightning from ProbSevere's flash rate. Neither is exact strike locations."
        case .driving:
            return "Railroad crossings, pavement ends, low-water crossings, black ice on bridges, deer zones, last gas and dead zones from the map layers you have on. One shared low priority with its own sound; it never interrupts anything."
        case .fatigue:
            return "Hours-awake and drive-home checks from Chase › My chase while a chase is open."
        case .localReport:
            return "Urgent items from Feed › Local. Which items count as urgent (and how far away) is set in that section's settings; this sets how they sound."
        }
    }

    /// What the distance setting means, or nil when it doesn't apply.
    public var distanceLabel: String? {
        switch self {
        case .stormTrack: return "Storms within"
        case .blowingSnow: return "Stations within"
        case .firstStorm: return "Within this far of your target"
        case .lightning: return "Lightning within"
        case .localReport: return "Reports within"
        case .driving, .fatigue: return nil
        }
    }

    /// Highest priority the editor allows (driving alerts stay below warnings).
    public var maxPriority: Int { self == .driving ? 4 : 10 }

    public var canEverInterrupt: Bool { self != .driving }

    public var defaultRule: ProductRule {
        switch self {
        case .stormTrack:
            return ProductRule(mode: .toneThenSpeak, tone: .doubleBeep, maxDistanceMiles: 60, priority: 6, announceUpdates: true,
                               announceEnding: false, notify: true)
        case .blowingSnow:
            return ProductRule(mode: .toneThenSpeak, tone: .chimeDown, maxDistanceMiles: 30, priority: 5, announceUpdates: false,
                               announceEnding: false, notify: true)
        case .firstStorm:
            return ProductRule(mode: .toneThenSpeak, tone: .ping, maxDistanceMiles: 40, priority: 4, announceUpdates: false,
                               announceEnding: false, notify: true)
        case .lightning:
            return ProductRule(mode: .toneThenSpeak, tone: .tripleBeep, maxDistanceMiles: 10, priority: 6, announceUpdates: false,
                               announceEnding: false, notify: true)
        case .driving:
            return ProductRule(mode: .toneThenSpeak, tone: .road, maxDistanceMiles: 0, priority: 2, canInterrupt: false,
                               announceUpdates: false, announceEnding: false, notify: false)
        case .fatigue:
            return ProductRule(mode: .speak, tone: .chimeDown, maxDistanceMiles: 0, priority: 3, announceUpdates: false,
                               announceEnding: false, notify: false)
        case .localReport:
            return ProductRule(mode: .toneThenSpeak, tone: .doubleBeep, maxDistanceMiles: 0, priority: 5, announceUpdates: false,
                               announceEnding: false, notify: false)
        }
    }

    /// Defaults for one of the radio's built-in profiles: Quiet keeps them in the feed with a tone for the important
    /// ones, Overnight keeps only life-safety ones (none of these) in the feed.
    public func defaultRule(profileID: String) -> ProductRule {
        var r = defaultRule
        switch profileID {
        case "quiet":
            r.mode = [.stormTrack, .lightning].contains(self) ? .tone : .notifyOnly
            if self == .driving || self == .fatigue { r.enabled = false; r.mode = .off }
        case "overnight":
            r.mode = .notifyOnly
            r.notify = false
            if [.driving, .fatigue, .firstStorm].contains(self) { r.enabled = false; r.mode = .off }
        default:
            break
        }
        return r
    }
}
