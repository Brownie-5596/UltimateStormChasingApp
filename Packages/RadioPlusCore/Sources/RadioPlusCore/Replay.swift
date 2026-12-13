import Foundation
import StormRadioCore

/// Recorded situations for each new announcement type, run through the same code the radio uses. The app lists them in
/// Settings › Chasing › Radio additions › Try each announcement; the tests pin their wording.
public struct RadioPlusScenario: Identifiable, Sendable {
    public var id: String
    public var kind: RadioPlusKind
    public var title: String
    public var detail: String
    /// The announcements it produces with these settings (empty when the type is off for the profile).
    public var run: @Sendable (_ settings: RadioPlusSettings, _ profileID: String, _ now: Date) -> [Announcement]
}

public enum RadioPlusReplay {
    /// Grand Forks area, driving south on I-29 (heading 180) for the winter cases; near York, Nebraska, driving north
    /// for the summer ones.
    public static let grandForks = GeoPoint(lat: 47.925, lon: -97.032)
    public static let york = GeoPoint(lat: 40.868, lon: -97.592)

    public static let all: [RadioPlusScenario] = [stormTrack, blowingSnow, wssi, firstEcho, engineFirstStorm, lightningEngine,
                                                  lightningRadar, driving, fatigue, localReport]

    static func announcer(_ k: RadioPlusKind, _ s: RadioPlusSettings, _ pid: String) -> RadioPlusAnnouncer {
        RadioPlusAnnouncer(kind: k, settings: s, profileID: pid)
    }

    public static let stormTrack = RadioPlusScenario(
        id: "track", kind: .stormTrack, title: "Supercell 18 miles west, moving east",
        detail: "Two radar scans of a storm with a 40 percent tornado chance, headed straight for you while you drive north.") { s, pid, now in
        let you = york
        let start = Geo.destination(from: you, bearingDegrees: 268, miles: 18)
        func cell(_ minutes: Double) -> RadarCell {
            RadarCell(id: "replay-1", time: now.addingTimeInterval(minutes * 60),
                      center: Geo.destination(from: start, bearingDegrees: 88, miles: 40 * minutes / 60),
                      heading: 88, speedMPH: 40, probSevere: 85, probTor: 40, hailInches: 1.6, flashRate: 14)
        }
        var w = StormTrackWatch()
        let a = announcer(.stormTrack, s, pid)
        _ = w.update(cells: [cell(-2)], you: you, heading: 0, now: now.addingTimeInterval(-120), warnings: [], announcer: a,
                     options: s.stormTrack, directions: s.relativeDirections)
        return w.update(cells: [cell(0)], you: you, heading: 0, now: now, warnings: [], announcer: a, options: s.stormTrack,
                        directions: s.relativeDirections)
    }

    public static let blowingSnow = RadioPlusScenario(
        id: "blsn", kind: .blowingSnow, title: "Ground blizzard south of Grand Forks",
        detail: "A station 18 miles ahead on I-29 reports a quarter mile visibility with 45 mile per hour gusts and blowing snow.") { s, pid, now in
        let you = grandForks
        let obs = [
            SurfaceOb(station: "RDR", name: "Thompson", state: "ND", point: Geo.destination(from: you, bearingDegrees: 185, miles: 18),
                      time: now.addingTimeInterval(-600), visibilityMiles: 0.25, windKnots: 31, gustKnots: 39, tempF: 4, wxcodes: ["BLSN"]),
            SurfaceOb(station: "HIL", name: "Hillsboro", state: "ND", point: Geo.destination(from: you, bearingDegrees: 190, miles: 28),
                      time: now.addingTimeInterval(-900), visibilityMiles: 0.5, windKnots: 28, gustKnots: 36, tempF: 3),
            SurfaceOb(station: "GFK", name: "Grand Forks", state: "ND", point: you, time: now, visibilityMiles: 7, windKnots: 18, gustKnots: 27),
        ]
        var w = BlowingSnowWatch()
        return [w.update(obs: obs, you: you, heading: 180, now: now, announcer: announcer(.blowingSnow, s, pid), options: s.blowingSnow)].compactMap { $0 }
    }

    public static let wssi = RadioPlusScenario(
        id: "wssi", kind: .blowingSnow, title: "Major blowing snow impacts (WSSI)",
        detail: "The Winter Storm Severity Index shows major blowing snow where you are, through tomorrow.") { s, pid, now in
        var w = BlowingSnowWatch()
        let result = WSSI.Result(impact: .major, start: now.addingTimeInterval(-3600), end: now.addingTimeInterval(26 * 3600))
        return [w.update(wssi: result, ahead: false, now: now, announcer: announcer(.blowingSnow, s, pid), options: s.blowingSnow)].compactMap { $0 }
    }

    public static let firstEcho = RadioPlusScenario(
        id: "echo", kind: .firstStorm, title: "First echo near the target (radar stand-in)",
        detail: "After a quiet hour, the first radar storm object pops up 14 miles southwest of you.") { s, pid, now in
        var w = FirstEchoWatch()
        let you = york
        _ = w.update(cells: [], target: you, radiusMiles: 40, quietMinutes: s.firstStorm.quietMinutes, now: now.addingTimeInterval(-7200))
        let c = RadarCell(id: "replay-echo", time: now, center: Geo.destination(from: you, bearingDegrees: 225, miles: 14), probSevere: 3, flashRate: 2)
        guard let hit = w.update(cells: [c], target: you, radiusMiles: 40, quietMinutes: s.firstStorm.quietMinutes, now: now) else { return [] }
        let text = FirstEchoWatch.spoken(hit, target: you, targetName: "", you: you, heading: 0, compass: .eight)
        return [announcer(.firstStorm, s, pid).make(id: "echo-replay", date: now, title: "First echo · 14 mi SW", spoken: text,
                                                    point: hit.center, miles: 14)].compactMap { $0 }
    }

    public static let engineFirstStorm = RadioPlusScenario(
        id: "tower", kind: .firstStorm, title: "Storm detector: tower going up",
        detail: "The background engine's storm detector (spec 14) sends a first-storm ping.") { s, pid, now in
        let p = EnginePing(id: "ping:replay", type: "first-storm", title: "Tower going up 12 mi W of you",
                           message: "Cloud tops cooling −18 °C in 10 min. https://example.com/x", priority: 4, time: now,
                           lat: york.lat, lon: york.lon - 0.25)
        return [announcer(.firstStorm, s, pid).make(id: p.id, date: now, title: p.title, spoken: "First storm going up. " + p.spoken,
                                                    point: p.point, miles: 12)].compactMap { $0 }
    }

    public static let lightningEngine = RadioPlusScenario(
        id: "glm", kind: .lightning, title: "Close lightning (engine flashes)",
        detail: "The engine's lightning mapper feed shows a flash 6 miles west while you drive north.") { s, pid, now in
        let you = york
        let f = Geo.destination(from: you, bearingDegrees: 275, miles: 6)
        var w = LightningWatch()
        guard let hit = w.update(flashes: [LightningFlash(id: "glm:replay", time: now.addingTimeInterval(-40), lat: f.lat, lon: f.lon)],
                                 cells: nil, you: you, now: now, maxMiles: s.rule(.lightning, profileID: pid).maxDistanceMiles,
                                 options: s.lightning) else { return [] }
        return [announcer(.lightning, s, pid).make(date: now, title: "Close lightning · 6 mi W",
                                                   spoken: LightningWatch.spoken(hit, you: you, heading: 0, now: now, compass: .eight),
                                                   point: hit.point, miles: hit.miles)].compactMap { $0 }
    }

    public static let lightningRadar = RadioPlusScenario(
        id: "flashrate", kind: .lightning, title: "Close lightning (radar fallback)",
        detail: "No engine: a ProbSevere storm 8 miles northeast has 12 flashes a minute.") { s, pid, now in
        let you = york
        var o = s.lightning
        o.useEngine = false
        let c = RadarCell(id: "replay-l", time: now, center: Geo.destination(from: you, bearingDegrees: 45, miles: 8), probSevere: 20, flashRate: 12)
        var w = LightningWatch()
        guard let hit = w.update(flashes: [], cells: [c], you: you, now: now, maxMiles: s.rule(.lightning, profileID: pid).maxDistanceMiles,
                                 options: o) else { return [] }
        return [announcer(.lightning, s, pid).make(date: now, title: "Lightning in a storm · 8 mi NE",
                                                   spoken: LightningWatch.spoken(hit, you: you, heading: nil, now: now, compass: .eight),
                                                   point: hit.point, miles: hit.miles)].compactMap { $0 }
    }

    /// Exactly what the map's driving alerts send today, routed into the driving category.
    public static let driving = RadioPlusScenario(
        id: "drive", kind: .driving, title: "Driving alert: railroad crossing",
        detail: "The map's Railroads layer warns of a crossing ahead (driving alerts share one low-priority sound).") { s, pid, now in
        let raw = Announcement(date: now, category: .system, title: "Railroad crossing · 0.4 mi", spokenText: "Railroad crossing in half a mile",
                               mode: .toneThenSpeak, tone: .blip, priority: 2, notify: false)
        return [RadioPlusRetagger.route(raw, settings: s, profileID: pid, you: york)].compactMap { $0 }
    }

    public static let fatigue = RadioPlusScenario(
        id: "fatigue", kind: .fatigue, title: "Fatigue check",
        detail: "The chase log's fatigue tracker after 14 hours awake.") { s, pid, now in
        let raw = Announcement(date: now, category: .system, title: "Fatigue check",
                               spokenText: "You've been awake 14 hours. The drive home is about 3 hours. Plan a stop.",
                               mode: .speak, priority: 3, notify: false, kind: "chaselog")
        return [RadioPlusRetagger.route(raw, settings: s, profileID: pid, you: york)].compactMap { $0 }
    }

    public static let localReport = RadioPlusScenario(
        id: "local", kind: .localReport, title: "Urgent local report",
        detail: "Feed › Local reads an urgent report of a tornado on the ground 9 miles away.") { s, pid, now in
        let raw = Announcement(id: "local-replay", date: now, category: .report, title: "Tornado on the ground · 9 mi NW",
                               spokenText: "Local report from the county emergency manager: tornado on the ground 9 miles northwest of you.",
                               mode: .toneThenSpeak, tone: .doubleBeep, priority: 5, canInterrupt: false, notify: false, kind: "Local report",
                               point: Geo.destination(from: york, bearingDegrees: 315, miles: 9))
        return [RadioPlusRetagger.route(raw, settings: s, profileID: pid, you: york)].compactMap { $0 }
    }
}
