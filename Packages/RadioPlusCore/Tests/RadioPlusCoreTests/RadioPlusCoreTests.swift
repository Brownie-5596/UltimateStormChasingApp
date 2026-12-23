import XCTest
import StormRadioCore
import ChaseKit
import DashboardCore
import RadioPlusShared
@testable import RadioPlusCore

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)
            ?? Bundle.module.resourceURL!.appendingPathComponent("Fixtures").appendingPathComponent(name)
        return try Data(contentsOf: url)
    }
}

let utc = TimeZone(identifier: "UTC")!
func date(_ iso: String) -> Date { WxDate.iso(iso)! }
var utcCalendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = utc; return c }

final class RulesAndSettingsTests: XCTestCase {
    func testDefaultsPerProfileAndOverrides() {
        var s = RadioPlusSettings.defaults
        XCTAssertEqual(s.rule(.driving, profileID: "chase").tone, .road)
        XCTAssertEqual(s.rule(.driving, profileID: "chase").priority, 2)
        XCTAssertFalse(s.rule(.driving, profileID: "chase").canInterrupt)
        XCTAssertEqual(s.rule(.stormTrack, profileID: "quiet").mode, .tone)
        XCTAssertEqual(s.rule(.driving, profileID: "overnight").enabled, false)
        XCTAssertEqual(s.rule(.lightning, profileID: "overnight").mode, .notifyOnly)
        // Driving alerts can never outrank warnings or interrupt.
        var r = s.rule(.driving, profileID: "chase")
        r.priority = 9
        r.canInterrupt = true
        s.setRule(r, for: .driving, profileID: "chase")
        XCTAssertEqual(s.rule(.driving, profileID: "chase").priority, 4)
        XCTAssertFalse(s.rule(.driving, profileID: "chase").canInterrupt)
        // Other profiles keep defaults.
        XCTAssertEqual(s.rule(.driving, profileID: "home").priority, 2)
        s.resetRules(profileID: "chase")
        XCTAssertEqual(s.rule(.driving, profileID: "chase").priority, 2)
    }

    func testSettingsDecodeLeniently() throws {
        // An old chase-settings.json with no radio additions, and one with only part of them.
        var chase = ChaseSettings.defaults
        XCTAssertEqual(chase.module(RadioPlusSettings.self), .defaults)
        var s = RadioPlusSettings.defaults
        s.quietHours.enabled = true
        s.setRule(ProductRule(enabled: false, mode: .off), for: .fatigue, profileID: "chase")
        chase.setModule(s)
        let data = try ChaseSettingsIO.encode(chase)
        let back = try ChaseSettingsIO.decode(data)
        XCTAssertEqual(back.module(RadioPlusSettings.self), s)

        let partial = #"{"modules": {"radioplus": {"quietHours": {"enabled": true, "startMinute": 1320}}}}"#
        let p = try ChaseSettingsIO.decode(Data(partial.utf8)).module(RadioPlusSettings.self)
        XCTAssertTrue(p.quietHours.enabled)
        XCTAssertEqual(p.quietHours.startMinute, 1320)
        XCTAssertEqual(p.quietHours.endMinute, QuietHours().endMinute)
        XCTAssertEqual(p.stormTrack, StormTrackOptions())
    }

    func testAnnouncerAppliesRule() {
        let rule = ProductRule(mode: .tone, tone: .ping, maxDistanceMiles: 10, priority: 7, canInterrupt: true, notify: false)
        let an = RadioPlusAnnouncer(kind: .lightning, rule: rule)
        XCTAssertNil(an.make(date: Date(), title: "t", spoken: "s", miles: 12))
        let a = an.make(date: Date(), title: "t", spoken: "s", miles: 6)!
        XCTAssertEqual(a.category, .lightning)
        XCTAssertEqual(a.mode, .tone)
        XCTAssertEqual(a.tone, .ping)
        XCTAssertEqual(a.priority, 7)
        XCTAssertTrue(a.canInterrupt)
        XCTAssertFalse(a.notify)
        XCTAssertNil(RadioPlusAnnouncer(kind: .lightning, rule: .disabled).make(date: Date(), title: "t", spoken: "s"))
        // 0 miles means any distance for the new types.
        let any = RadioPlusAnnouncer(kind: .stormTrack, rule: ProductRule(maxDistanceMiles: 0))
        XCTAssertNotNil(any.make(date: Date(), title: "t", spoken: "s", miles: 500))
    }

    func testRetaggerRecognizesOtherModules() {
        let s = RadioPlusSettings.defaults
        // DrivingAlertMonitor (App/Map) today.
        let drive = Announcement(date: Date(), category: .system, title: "Railroad crossing", spokenText: "Railroad crossing ahead",
                                 mode: .toneThenSpeak, tone: .blip, priority: 2, notify: false)
        let d = RadioPlusRetagger.route(drive, settings: s, profileID: "chase", you: nil)!
        XCTAssertEqual(d.category, .driving)
        XCTAssertEqual(d.tone, .road)
        XCTAssertFalse(d.canInterrupt)
        // ChaseLog's fatigue check.
        let fat = Announcement(date: Date(), category: .system, title: "Fatigue check", spokenText: "x", priority: 3, notify: false, kind: "chaselog")
        XCTAssertEqual(RadioPlusRetagger.route(fat, settings: s, profileID: "chase", you: nil)?.category, .fatigue)
        // Other chase log messages stay as they are.
        let other = Announcement(date: Date(), category: .system, title: "Chase started", spokenText: "x", priority: 3, notify: false, kind: "chaselog")
        XCTAssertEqual(RadioPlusRetagger.route(other, settings: s, profileID: "chase", you: nil), other)
        // Feed › Local.
        let local = Announcement(date: Date(), category: .report, title: "Tornado", spokenText: "x", tone: .ping, priority: 7, notify: false,
                                 kind: "Local report", point: GeoPoint(lat: 41, lon: -96))
        let l = RadioPlusRetagger.route(local, settings: s, profileID: "chase", you: GeoPoint(lat: 41.1, lon: -96))!
        XCTAssertEqual(l.category, .localReport)
        XCTAssertEqual(l.priority, 5)
        // Turned off → dropped.
        var off = s
        off.setRule(ProductRule(enabled: false, mode: .off), for: .driving, profileID: "chase")
        XCTAssertNil(RadioPlusRetagger.route(drive, settings: off, profileID: "chase", you: nil))
        // Warnings and regular reports are never touched.
        let warning = Announcement(date: Date(), category: .warning, title: "Tornado Warning", spokenText: "x", tone: .blip, priority: 2, notify: false)
        XCTAssertEqual(RadioPlusRetagger.route(warning, settings: off, profileID: "chase", you: nil), warning)
        // Distance from the rule applies to local reports with a position.
        var near = s
        var r = s.rule(.localReport, profileID: "chase")
        r.maxDistanceMiles = 5
        near.setRule(r, for: .localReport, profileID: "chase")
        XCTAssertNil(RadioPlusRetagger.route(local, settings: near, profileID: "chase", you: GeoPoint(lat: 41.5, lon: -96)))
    }
}

final class RoadStationTests: XCTestCase {
    /// Minnesota road stations, December 22, 2026: one reported a 190-knot gust with a 16-knot wind.
    func testBrokenGustIsIgnored() throws {
        let obs = try IEMCurrents.parse(Fixture.data("iem_mn_rwis_bad_gust.json"))
        XCTAssertNil(try XCTUnwrap(obs.first { $0.station == "MN084" }).gustKnots)
        XCTAssertEqual(try XCTUnwrap(obs.first { $0.station == "MN081" }?.gustKnots), 17.49, accuracy: 0.1)
        XCTAssertEqual(IEMCurrents.gust(62, wind: 40), 62)
    }
}

final class QuietHoursTests: XCTestCase {
    func testOvernightWindow() {
        let q = QuietHours(enabled: true, startMinute: 22 * 60 + 30, endMinute: 6 * 60 + 30, breakthroughPriority: 8)
        let cal = utcCalendar
        XCTAssertTrue(q.isQuiet(at: date("2026-06-01T23:00:00Z"), calendar: cal))
        XCTAssertTrue(q.isQuiet(at: date("2026-06-02T03:00:00Z"), calendar: cal))
        XCTAssertFalse(q.isQuiet(at: date("2026-06-02T07:00:00Z"), calendar: cal))
        XCTAssertFalse(q.isQuiet(at: date("2026-06-01T21:00:00Z"), calendar: cal))
        XCTAssertEqual(q.window(containing: date("2026-06-02T03:00:00Z"), calendar: cal)?.end, date("2026-06-02T06:30:00Z"))
        XCTAssertEqual(q.nextStart(after: date("2026-06-01T12:00:00Z"), calendar: cal), date("2026-06-01T22:30:00Z"))
        XCTAssertFalse(QuietHours(enabled: false).isQuiet(at: date("2026-06-01T23:00:00Z"), calendar: cal))
    }

    func testDaytimeWindowAndWeekdays() {
        // Weekday afternoons only (Mon–Fri), 1 PM to 5 PM.
        let q = QuietHours(enabled: true, startMinute: 13 * 60, endMinute: 17 * 60, weekdays: [2, 3, 4, 5, 6])
        let cal = utcCalendar
        XCTAssertTrue(q.isQuiet(at: date("2026-06-03T14:00:00Z"), calendar: cal))   // Wednesday
        XCTAssertFalse(q.isQuiet(at: date("2026-06-06T14:00:00Z"), calendar: cal))  // Saturday
    }

    func testApplyKeepsWarningsAndSilencesTheRest() {
        let q = QuietHours(enabled: true, startMinute: 22 * 60, endMinute: 6 * 60, breakthroughPriority: 8)
        let night = date("2026-06-02T03:00:00Z")
        let tor = Announcement(date: night, category: .warning, title: "Tornado Warning", spokenText: "x", mode: .toneThenSpeak, priority: 9)
        let md = Announcement(date: night, category: .md, title: "MD", spokenText: "x", mode: .speak, priority: 4)
        XCTAssertEqual(q.apply(tor, now: night, calendar: utcCalendar).mode, .toneThenSpeak)
        XCTAssertEqual(q.apply(md, now: night, calendar: utcCalendar).mode, .notifyOnly)
        XCTAssertEqual(q.apply(md, now: date("2026-06-02T12:00:00Z"), calendar: utcCalendar).mode, .speak)
        // New winter warnings play whatever their priority; their updates and endings, and advisories, don't.
        func winter(_ c: AnnouncementCategory, _ kind: String, _ title: String) -> AnnounceMode {
            q.apply(Announcement(date: night, category: c, title: title, spokenText: "x", mode: .speak, priority: 4, kind: kind), now: night,
                    calendar: utcCalendar).mode
        }
        XCTAssertEqual(winter(.warning, "Blizzard Warning", "Blizzard Warning"), .speak)
        XCTAssertEqual(winter(.warning, "Winter Storm Warning", "Winter Storm Warning"), .speak)
        XCTAssertEqual(winter(.location, "Blizzard Warning", "Entered Blizzard Warning"), .speak)
        XCTAssertEqual(winter(.location, "Blizzard Warning", "Left Blizzard Warning"), .notifyOnly)
        XCTAssertEqual(winter(.update, "Blizzard Warning", "Blizzard Warning"), .notifyOnly)
        XCTAssertEqual(winter(.warning, "Winter Weather Advisory", "Winter Weather Advisory"), .notifyOnly)
        XCTAssertEqual(QuietHours.summary(held: 3), "Quiet hours are over. 3 messages came in. They're in the feed.")
        XCTAssertNil(QuietHours.summary(held: 0))
        XCTAssertEqual(QuietHours.clockText(22 * 60 + 30), "10:30 PM")
        XCTAssertEqual(QuietHours.clockText(6 * 60), "6 AM")
        XCTAssertEqual(QuietHours.clockText(12 * 60), "12 PM")
    }
}

final class StormTrackTests: XCTestCase {
    let you = GeoPoint(lat: 40.868, lon: -97.592)
    let now = date("2026-05-20T23:30:00Z")

    func cell(id: String = "1", minutes: Double, start: GeoPoint, heading: Double = 90, mph: Double = 40, probSevere: Double = 80,
              probTor: Double = 5, hail: Double? = 1.75) -> RadarCell {
        RadarCell(id: id, time: now.addingTimeInterval(minutes * 60), center: Geo.destination(from: start, bearingDegrees: heading, miles: mph * minutes / 60),
                  heading: heading, speedMPH: mph, probSevere: probSevere, probTor: probTor, hailInches: hail, flashRate: 4)
    }

    func testParsesProbSevereFixture() throws {
        let snap = try ProbSevere.parse(try Fixture.data("probsevere.json"))
        let cells = RadarCell.cells(from: snap, fetchedAt: now)
        XCTAssertEqual(cells.count, 4)
        let first = cells.first { $0.id == "120465" }!
        XCTAssertEqual(first.probSevere, 39)
        XCTAssertEqual(first.flashRate, 14)
        XCTAssertNotNil(first.motion)
        XCTAssertEqual(first.heading!, 90, accuracy: 1)   // MOTION_EAST only: moving east
        XCTAssertEqual(first.time, date("2026-12-13T21:36:40Z"))
    }

    func testAnnouncesOncePerLeadTimeAfterTwoScans() {
        let start = Geo.destination(from: you, bearingDegrees: 270, miles: 18)
        var w = StormTrackWatch()
        let an = RadioPlusAnnouncer(kind: .stormTrack, rule: RadioPlusKind.stormTrack.defaultRule)
        let o = StormTrackOptions()
        // First scan: not trusted yet.
        XCTAssertTrue(w.update(cells: [cell(minutes: -2, start: start)], you: you, heading: 0, now: now.addingTimeInterval(-120),
                               warnings: [], announcer: an, options: o, timeZone: utc).isEmpty)
        // Second scan: about 30 minutes out → one announcement.
        let a = w.update(cells: [cell(minutes: 0, start: start)], you: you, heading: 0, now: now, warnings: [], announcer: an, options: o, timeZone: utc)
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].category, .stormTrack)
        XCTAssertEqual(a[0].spokenText,
                       "Radar estimate. A storm with up to 1 and three quarter inch hail is headed your way, to your left. Arrival in about 27 minutes, around 11:57. It is 18 miles to the west, moving east at 40 miles per hour.")
        XCTAssertTrue(a[0].title.hasPrefix("Storm headed your way · 27 min · 18 mi W"), a[0].title)
        XCTAssertNotNil(w.soonest)
        // Same storm next scan: nothing new until it's under 15 minutes.
        XCTAssertTrue(w.update(cells: [cell(minutes: 2, start: start)], you: you, heading: 0, now: now.addingTimeInterval(120),
                               warnings: [], announcer: an, options: o, timeZone: utc).isEmpty)
        let later = w.update(cells: [cell(minutes: 20, start: start)], you: you, heading: nil, now: now.addingTimeInterval(1200),
                             warnings: [], announcer: an, options: o, timeZone: utc)
        XCTAssertEqual(later.count, 1)
        XCTAssertTrue(later[0].spokenText.contains("Arrival in about 7 minutes"), later[0].spokenText)
        XCTAssertFalse(later[0].spokenText.contains("your left"), "no heading, no relative direction")
    }

    func testNewIDNearOldCellDoesNotRepeat() {
        let start = Geo.destination(from: you, bearingDegrees: 270, miles: 18)
        var w = StormTrackWatch()
        let an = RadioPlusAnnouncer(kind: .stormTrack, rule: RadioPlusKind.stormTrack.defaultRule)
        _ = w.update(cells: [cell(id: "a", minutes: -2, start: start)], you: you, heading: nil, now: now.addingTimeInterval(-120), warnings: [], announcer: an, options: StormTrackOptions())
        XCTAssertEqual(w.update(cells: [cell(id: "a", minutes: 0, start: start)], you: you, heading: nil, now: now, warnings: [], announcer: an, options: StormTrackOptions()).count, 1)
        // ProbSevere gives the same storm a new id: it keeps its history.
        XCTAssertTrue(w.update(cells: [cell(id: "b", minutes: 2, start: start)], you: you, heading: nil, now: now.addingTimeInterval(120), warnings: [], announcer: an, options: StormTrackOptions()).isEmpty)
    }

    func testSkipsWeakMissingAndWarnedStorms() {
        let start = Geo.destination(from: you, bearingDegrees: 270, miles: 18)
        let an = RadioPlusAnnouncer(kind: .stormTrack, rule: RadioPlusKind.stormTrack.defaultRule)
        let o = StormTrackOptions()
        func run(_ c: (Double) -> RadarCell, warnings: [GeoShape] = []) -> [Announcement] {
            var w = StormTrackWatch()
            _ = w.update(cells: [c(-2)], you: you, heading: nil, now: now.addingTimeInterval(-120), warnings: warnings, announcer: an, options: o)
            return w.update(cells: [c(0)], you: you, heading: nil, now: now, warnings: warnings, announcer: an, options: o)
        }
        XCTAssertTrue(run { self.cell(minutes: $0, start: start, probSevere: 10, hail: 0.5) }.isEmpty, "weak storm")
        XCTAssertTrue(run { self.cell(minutes: $0, start: start, heading: 0) }.isEmpty, "moving north, misses you")
        let box = GeoShape(ring: Geo.circle(center: start, radiusMiles: 8))
        XCTAssertTrue(run({ self.cell(minutes: $0, start: start) }, warnings: [box]).isEmpty, "already warned")
        XCTAssertEqual(run { self.cell(minutes: $0, start: start, probSevere: 10, probTor: 45, hail: nil) }.first?.spokenText.contains("45 percent chance of a tornado"), true)
    }

    func testFirstEcho() {
        var w = FirstEchoWatch()
        let target = you
        let near = RadarCell(id: "e", time: now, center: Geo.destination(from: target, bearingDegrees: 225, miles: 14), flashRate: 2)
        // First check learns what's there: storms already up aren't "first".
        XCTAssertNil(w.update(cells: [near], target: target, radiusMiles: 40, quietMinutes: 60, now: now))
        XCTAssertNil(w.update(cells: [], target: target, radiusMiles: 40, quietMinutes: 60, now: now.addingTimeInterval(1800)))
        XCTAssertNil(w.update(cells: [near], target: target, radiusMiles: 40, quietMinutes: 60, now: now.addingTimeInterval(2400)), "not quiet long enough")
        XCTAssertNil(w.update(cells: [], target: target, radiusMiles: 40, quietMinutes: 60, now: now.addingTimeInterval(3000)))
        let hit = w.update(cells: [near], target: target, radiusMiles: 40, quietMinutes: 60, now: now.addingTimeInterval(2400 + 3700))
        XCTAssertEqual(hit?.id, "e")
        XCTAssertEqual(FirstEchoWatch.spoken(near, target: target, targetName: "", you: target, heading: 0, compass: .eight),
                       "First storm going up. Radar shows a first echo 14 miles southwest of you, behind you and to your left. It already has lightning.")
        XCTAssertEqual(FirstEchoWatch.spoken(near, target: target, targetName: "york", you: nil, heading: nil, compass: .eight),
                       "First storm going up. Radar shows a first echo 14 miles southwest of york. It already has lightning.")
    }

    func testLightning() {
        var w = LightningWatch()
        let o = LightningOptions()
        let f6 = Geo.destination(from: you, bearingDegrees: 270, miles: 6)
        let f3 = Geo.destination(from: you, bearingDegrees: 270, miles: 2.5)
        func flash(_ p: GeoPoint, _ sec: Double) -> LightningFlash { LightningFlash(id: "\(sec)", time: now.addingTimeInterval(sec), lat: p.lat, lon: p.lon) }
        let hit = w.update(flashes: [flash(f6, -30)], cells: nil, you: you, now: now, maxMiles: 10, options: o)!
        XCTAssertEqual(hit.miles, 6, accuracy: 0.1)
        XCTAssertEqual(LightningWatch.spoken(hit, you: you, heading: 0, now: now, compass: .eight),
                       "Close lightning. A flash 6 miles to the west, to your left.")
        // Not again 2 minutes later at the same distance…
        XCTAssertNil(w.update(flashes: [flash(f6, 90)], cells: nil, you: you, now: now.addingTimeInterval(120), maxMiles: 10, options: o))
        // …but yes when it's 3+ miles closer.
        XCTAssertNotNil(w.update(flashes: [flash(f3, 150)], cells: nil, you: you, now: now.addingTimeInterval(180), maxMiles: 10, options: o))
        // Too far / too old.
        var w2 = LightningWatch()
        XCTAssertNil(w2.update(flashes: [flash(Geo.destination(from: you, bearingDegrees: 0, miles: 15), -10)], cells: nil, you: you, now: now, maxMiles: 10, options: o))
        XCTAssertNil(w2.update(flashes: [flash(f6, -900)], cells: nil, you: you, now: now, maxMiles: 10, options: o))
        // Fallback from radar cells only when there are no flashes.
        let c = RadarCell(id: "c", time: now, center: Geo.destination(from: you, bearingDegrees: 45, miles: 8), flashRate: 12)
        let fb = w2.update(flashes: [], cells: [c], you: you, now: now, maxMiles: 10, options: o)!
        XCTAssertTrue(fb.stormEstimate)
        XCTAssertEqual(LightningWatch.spoken(fb, you: you, heading: nil, now: now, compass: .eight),
                       "Close lightning. A storm with lightning is 8 miles to the northeast. About 12 flashes a minute. Satellite estimate, not exact strikes.")
    }

    func testEnginePingSpeech() {
        let p = EnginePing(id: "x", type: "first-storm", title: "Tower going up 12 mi W of you",
                           message: "Cloud tops cooling −18 °C in 10 min. More at https://example.com/a")
        XCTAssertEqual(p.spoken, "Tower going up 12 miles west of you. Cloud tops cooling minus 18 degrees in 10 minutes.")
    }
}

final class BlowingSnowTests: XCTestCase {
    let now = date("2026-12-13T21:40:00Z")

    func testParsesIEMCurrents() throws {
        let obs = try IEMCurrents.parse(try Fixture.data("iem-currents.json"))
        XCTAssertEqual(obs.count, 3)
        let k = obs.first { $0.station == "9Y1" }!
        XCTAssertEqual(k.visibilityMiles, 0.25)
        XCTAssertEqual(k.wxcodes, ["-SN", "BLSN"])
        XCTAssertTrue(k.blowingSnow)
        XCTAssertNil(obs.first { $0.station == "HZE" }!.gustKnots)
        XCTAssertTrue(BlowingSnowWatch.qualifies(k, BlowingSnowOptions(), now: now))
        XCTAssertFalse(BlowingSnowWatch.qualifies(obs.first { $0.station == "FAR" }!, BlowingSnowOptions(), now: now))
        XCTAssertFalse(BlowingSnowWatch.qualifies(k, BlowingSnowOptions(), now: now.addingTimeInterval(3 * 3600)), "old ob")
    }

    func testNetworksNearAPoint() {
        let gf = GeoPoint(lat: 47.925, lon: -97.032)
        let nets = IEMCurrents.networks(near: gf, miles: 30, roadStations: true)
        XCTAssertTrue(nets.contains("ND_ASOS"))
        XCTAssertTrue(nets.contains("MN_ASOS"))
        XCTAssertTrue(nets.contains("MN_RWIS"))
        XCTAssertEqual(IEMCurrents.networks(near: GeoPoint(lat: 46.8, lon: -100.78), miles: 30, roadStations: true), ["ND_ASOS"])
    }

    func testWSSIParse() throws {
        XCTAssertNil(try WSSI.parse(try Fixture.data("wssi-empty.json")))
        let r = try WSSI.parse(try Fixture.data("wssi.json"))
        XCTAssertNotNil(r)
        XCTAssertGreaterThanOrEqual(r!.impact, .limited)
        XCTAssertEqual(WSSI.time("18Z 2026/12/13"), date("2026-12-13T18:00:00Z"))
        XCTAssertEqual(WSSIImpact(text: "MAJOR"), .major)
        XCTAssertEqual(WSSIImpact(text: "WINTER WEATHER AREA"), .limited)
        XCTAssertTrue(WSSI.pointURL(GeoPoint(lat: 47.9, lon: -97.0)).absoluteString.contains("MapServer/24/query?geometry=-97.0000,47.9000"))
    }

    func testStationWording() {
        let s = RadioPlusSettings.defaults
        let a = RadioPlusReplay.blowingSnow.run(s, "chase", now)
        XCTAssertEqual(a.count, 1)
        XCTAssertEqual(a[0].spokenText,
                       "Ground blizzard conditions. Thompson reports visibility one quarter mile with gusts to 45 miles per hour and blowing snow, 18 miles to the south, ahead of you. One more station nearby reports the same.")
        XCTAssertEqual(a[0].title, "Ground blizzard · ¼ mi at Thompson")
        XCTAssertEqual(BlowingSnowWatch.visibility(0.5), "one half mile")
        XCTAssertEqual(BlowingSnowWatch.visibility(0.1), "less than a quarter mile")
    }

    func testStationRepeatsHourlyAtMost() {
        let you = RadioPlusReplay.grandForks
        let ob = SurfaceOb(station: "X", name: "X", state: "ND", point: Geo.destination(from: you, bearingDegrees: 0, miles: 10), time: now,
                           visibilityMiles: 0.25, windKnots: 30, gustKnots: 40)
        var w = BlowingSnowWatch()
        let an = RadioPlusAnnouncer(kind: .blowingSnow, rule: RadioPlusKind.blowingSnow.defaultRule)
        XCTAssertNotNil(w.update(obs: [ob], you: you, heading: nil, now: now, announcer: an, options: BlowingSnowOptions()))
        XCTAssertNil(w.update(obs: [ob], you: you, heading: nil, now: now.addingTimeInterval(1800), announcer: an, options: BlowingSnowOptions()))
        XCTAssertNotNil(w.update(obs: [ob], you: you, heading: nil, now: now.addingTimeInterval(3700), announcer: an, options: BlowingSnowOptions()))
    }

    func testWSSIAnnouncesWhenWorse() {
        var w = BlowingSnowWatch()
        let an = RadioPlusAnnouncer(kind: .blowingSnow, rule: RadioPlusKind.blowingSnow.defaultRule)
        let o = BlowingSnowOptions()
        let end = date("2026-12-15T18:00:00Z")
        XCTAssertNil(w.update(wssi: WSSI.Result(impact: .minor, start: nil, end: end), ahead: false, now: now, announcer: an, options: o, timeZone: utc))
        let a = w.update(wssi: WSSI.Result(impact: .moderate, start: nil, end: end), ahead: false, now: now, announcer: an, options: o, timeZone: utc)
        XCTAssertEqual(a?.spokenText, "The Winter Storm Severity Index shows moderate blowing snow impacts where you are, through 6 PM Tuesday.")
        XCTAssertNil(w.update(wssi: WSSI.Result(impact: .moderate, start: nil, end: end), ahead: false, now: now.addingTimeInterval(1800), announcer: an, options: o, timeZone: utc))
        XCTAssertNotNil(w.update(wssi: WSSI.Result(impact: .major, start: nil, end: end), ahead: true, now: now.addingTimeInterval(3600), announcer: an, options: o, timeZone: utc))
        XCTAssertTrue(BlowingSnowWatch.inSeason(date("2026-01-15T12:00:00Z"), calendar: utcCalendar))
        XCTAssertFalse(BlowingSnowWatch.inSeason(date("2026-07-15T12:00:00Z"), calendar: utcCalendar))
    }
}

final class SnapshotTests: XCTestCase {
    let now = date("2026-05-20T23:30:00Z")

    func info(_ event: String, miles: Double?, bearing: Double?, inside: Bool, priority: Int) -> RadioSnapshotBuilder.AlertInput {
        RadioSnapshotBuilder.AlertInput(event: event, miles: miles, bearing: bearing, inside: inside, inRange: true, priority: priority,
                                        ends: now.addingTimeInterval(1800))
    }

    func testNearestAlertPicksInsideThenPriority() {
        let alerts = [info("Severe Thunderstorm Warning", miles: 4, bearing: 300, inside: false, priority: 7),
                      info("Tornado Warning", miles: 12, bearing: 270, inside: false, priority: 9)]
        let a = RadioSnapshotBuilder.nearestAlert(alerts, heading: 0) { _ in "#FF0000" }!
        XCTAssertEqual(a.title, "Tornado Warning")
        XCTAssertEqual(a.detail, "12 mi W · left")
        let inside = RadioSnapshotBuilder.nearestAlert(alerts + [info("Flood Advisory", miles: 0, bearing: nil, inside: true, priority: 3)], heading: nil) { _ in "#00FF00" }!
        XCTAssertEqual(inside.title, "Flood Advisory")
        XCTAssertEqual(inside.detail, "Your location")
    }

    func testSnapshotAndLiveState() throws {
        let you = GeoPoint(lat: 40.868, lon: -97.592)
        let q = QuietHours(enabled: true, startMinute: 22 * 60 + 30, endMinute: 6 * 60 + 30)
        let arrival = SnapshotPing(title: "Storm arrives", date: now.addingTimeInterval(900))
        let s = RadioSnapshotBuilder.make(alerts: [info("Tornado Warning", miles: 12, bearing: 270, inside: false, priority: 9)],
                                          monitoring: true, profileName: "Chase", you: you, heading: nil, now: now, timeZone: utc,
                                          sunsetReminderMinutes: 30, quiet: q, stormArrival: arrival, lastMessage: nil,
                                          calendar: utcCalendar) { _ in "#FF0000" }
        XCTAssertEqual(s.alertCount, 1)
        XCTAssertEqual(s.nextPing, arrival)
        XCTAssertNotNil(s.sunset)
        XCTAssertGreaterThan(s.sunset!, now)
        XCTAssertEqual(s.quietUntil, date("2026-05-21T06:30:00Z"), "23:30 is inside 10:30 PM – 6:30 AM")
        // Round trip through the file the widget reads.
        let back = RadioSnapshot.decode(s.encoded()!)!
        XCTAssertEqual(back.nearestAlert, s.nearestAlert)
        XCTAssertEqual(back.nextPing, s.nextPing)
        XCTAssertEqual(back.alertCount, 1)
        XCTAssertEqual(back.sunset!.timeIntervalSince1970, s.sunset!.timeIntervalSince1970, accuracy: 0.01)
        let live = RadioLiveState.make(from: s, stormArrival: arrival, now: now)
        XCTAssertEqual(live.headline, "Storm arrives")
        XCTAssertEqual(live.countdownLabel, "Arrives in")
        let noStorm = RadioLiveState.make(from: s, now: now)
        XCTAssertEqual(noStorm.headline, "Tornado Warning")
        XCTAssertEqual(noStorm.countdownLabel, "Ends in")
        let quiet = RadioSnapshotBuilder.make(alerts: [], monitoring: true, profileName: "Chase", you: nil, heading: nil,
                                              now: date("2026-05-21T04:00:00Z"), timeZone: utc, sunsetReminderMinutes: 0, quiet: q,
                                              stormArrival: nil, lastMessage: nil, calendar: utcCalendar) { _ in "" }
        XCTAssertEqual(quiet.quietUntil, date("2026-05-21T06:30:00Z"))
        XCTAssertEqual(quiet.nextPing?.title, "Quiet hours end")
        XCTAssertEqual(RadioLiveState.make(from: quiet, now: date("2026-05-21T04:00:00Z")).headline, "Monitoring · no alerts nearby")
    }

    func testAppGroupFromProvisioningProfile() {
        let plist = """
        garbage-before<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key><array><string>group.other</string><string>group.com.ultimatestormchasing.app.ABCDE12345</string></array>
        </dict></dict></plist>garbage-after
        """
        XCTAssertEqual(SharedGroup.groups(inProvisioningProfile: Data(plist.utf8)), ["group.other", "group.com.ultimatestormchasing.app.ABCDE12345"])
        XCTAssertEqual(SharedGroup.candidates(fromProfile: Data(plist.utf8)).first, "group.com.ultimatestormchasing.app.ABCDE12345")
        XCTAssertEqual(SharedGroup.candidates(fromProfile: nil), [SharedGroup.base])
    }
}

/// The replay list in Settings: every new type has a scenario, and each produces its announcement with default settings.
final class ReplayTests: XCTestCase {
    func testEveryKindHasAWorkingScenario() {
        let s = RadioPlusSettings.defaults
        let now = date("2026-05-20T23:30:00Z")
        for k in RadioPlusKind.allCases {
            XCTAssertTrue(RadioPlusReplay.all.contains { $0.kind == k }, "no scenario for \(k)")
        }
        for sc in RadioPlusReplay.all {
            let out = sc.run(s, "chase", now)
            XCTAssertEqual(out.count, 1, sc.id)
            XCTAssertEqual(out.first?.category, sc.kind.category, sc.id)
            XCTAssertFalse(out.first?.spokenText.contains("http") ?? true, sc.id)
        }
        // Turning a type off for the profile silences its scenario.
        var off = s
        off.setRule(ProductRule(enabled: false, mode: .off), for: .lightning, profileID: "chase")
        XCTAssertTrue(RadioPlusReplay.lightningEngine.run(off, "chase", now).isEmpty)
        // Overnight keeps driving alerts off.
        XCTAssertTrue(RadioPlusReplay.driving.run(s, "overnight", now).isEmpty)
    }

    func testReplayWording() {
        let s = RadioPlusSettings.defaults
        let now = date("2026-05-20T23:30:00Z")
        XCTAssertEqual(RadioPlusReplay.driving.run(s, "chase", now).first?.tone, .road)
        XCTAssertEqual(RadioPlusReplay.engineFirstStorm.run(s, "chase", now).first?.spokenText,
                       "First storm going up. Tower going up 12 miles west of you. Cloud tops cooling minus 18 degrees in 10 minutes.")
        let track = RadioPlusReplay.stormTrack.run(s, "chase", now).first!.spokenText
        XCTAssertTrue(track.hasPrefix("Radar estimate. A storm with a 40 percent chance of a tornado is headed your way, to your left."), track)
        XCTAssertTrue(track.hasSuffix("It has frequent lightning."), track)
    }
}
