import XCTest
@testable import StormRadioCore

/// Spec 12's hooks in the radio engine: new announcement types, the road tone and "ahead and to your left".
final class RadioAdditionsHookTests: XCTestCase {
    let utc = TimeZone(identifier: "UTC")!

    func testRelativeDirectionSectors() {
        // Driving north.
        XCTAssertEqual(RelativeDirection.of(bearing: 0, heading: 0), .ahead)
        XCTAssertEqual(RelativeDirection.of(bearing: 20, heading: 0), .ahead)
        XCTAssertEqual(RelativeDirection.of(bearing: 45, heading: 0), .aheadRight)
        XCTAssertEqual(RelativeDirection.of(bearing: 90, heading: 0), .right)
        XCTAssertEqual(RelativeDirection.of(bearing: 135, heading: 0), .behindRight)
        XCTAssertEqual(RelativeDirection.of(bearing: 180, heading: 0), .behind)
        XCTAssertEqual(RelativeDirection.of(bearing: 225, heading: 0), .behindLeft)
        XCTAssertEqual(RelativeDirection.of(bearing: 270, heading: 0), .left)
        XCTAssertEqual(RelativeDirection.of(bearing: 315, heading: 0), .aheadLeft)
        // Wrapping around north: heading 350, storm at 10 is straight ahead; at 300 it's ahead-left.
        XCTAssertEqual(RelativeDirection.of(bearing: 10, heading: 350), .ahead)
        XCTAssertEqual(RelativeDirection.of(bearing: 300, heading: 350), .aheadLeft)
        XCTAssertEqual(RelativeDirection.of(bearing: 200, heading: 10), .behind)
        XCTAssertEqual(RelativeDirection.aheadLeft.spoken, "ahead and to your left")
        XCTAssertEqual(RelativeDirection.behind.spoken, "behind you")
    }

    func testHeadingOnlyWhileMoving() {
        XCTAssertNil(RelativeDirection.heading(course: 90, speedMetersPerSecond: 0.5))
        XCTAssertNil(RelativeDirection.heading(course: -1, speedMetersPerSecond: 20))
        XCTAssertNil(RelativeDirection.heading(course: 90, speedMetersPerSecond: nil))
        XCTAssertEqual(RelativeDirection.heading(course: 90, speedMetersPerSecond: 25), 90)
        XCTAssertNil(RelativeDirection.phrase(bearing: 90, heading: nil))
    }

    func testRelativeBlockIsOffByDefaultAndAddedByNormalize() {
        var t = MessageTemplate.standard
        t.normalize()
        XCTAssertEqual(t.blocks.first { $0.kind == .relativeDirection }?.enabled, false)
        XCTAssertEqual(t.blocks.count, PhraseBlockKind.allCases.count)
    }

    func testRelativeBlockWording() {
        let now = date("2026-05-06T23:40:00Z")
        let a = makeAlert(sent: now, minutes: 30)
        // You're 6 miles southwest of the polygon's southwest corner, driving north-east (towards it).
        let user = Geo.destination(from: GeoPoint(lat: 35.10, lon: -97.40), bearingDegrees: 225, miles: 6)
        var t = MessageTemplate.standard
        t.blocks = [TemplateBlock(.event), TemplateBlock(.distance), TemplateBlock(.relativeDirection), TemplateBlock(.expires)]
        let ph = AlertPhraser(options: PhraseOptions(), template: t)
        let moving = AlertContext(reference: user, now: now, timeZone: utc, heading: 45)
        XCTAssertEqual(ph.compose(a, moving), "A severe thunderstorm warning was issued 6 miles to the northeast, ahead of you. It expires in 30 minutes, at 12:10.")
        let goingWest = AlertContext(reference: user, now: now, timeZone: utc, heading: 270)
        XCTAssertTrue(ph.compose(a, goingWest).contains("6 miles to the northeast, behind you and to your right."), ph.compose(a, goingWest))
        // Parked: no heading, compass direction only (same as before spec 12).
        let parked = AlertContext(reference: user, now: now, timeZone: utc)
        XCTAssertEqual(ph.compose(a, parked), "A severe thunderstorm warning was issued 6 miles to the northeast. It expires in 30 minutes, at 12:10.")
        // Custom format placeholder.
        var c = t
        c.useCustomFormat = true
        c.customFormat = "{event} {distance}, {relativeDirection}."
        XCTAssertEqual(AlertPhraser(options: PhraseOptions(), template: c).compose(a, moving), "Severe thunderstorm warning 6 miles to the northeast, ahead of you.")
    }

    func testMonitorPassesHeadingOnlyInGPSMode() async {
        var s = AppSettings.defaults
        var p = s.activeProfile
        p.location.mode = .gps
        p.template.blocks = [TemplateBlock(.event), TemplateBlock(.distance), TemplateBlock(.relativeDirection)]
        s.activeProfile = p
        let m = StormMonitor(settings: s)
        let user = Geo.destination(from: GeoPoint(lat: 35.10, lon: -97.40), bearingDegrees: 225, miles: 6)
        _ = await m.updateLocation(user, now: date("2026-05-06T23:40:00Z"))
        await m.setHeading(45)
        let heading = await m.heading
        XCTAssertEqual(heading, 45)
        let a = makeAlert(sent: date("2026-05-06T23:40:00Z"))
        let ctx = await m.context(a, now: date("2026-05-06T23:40:00Z"), verb: .issued)
        XCTAssertEqual(ctx.heading, 45)
    }

    func testNewCategoriesAndTone() {
        for c: AnnouncementCategory in [.stormTrack, .blowingSnow, .stormInitiation, .lightning, .driving, .fatigue, .localReport] {
            XCTAssertFalse(c.label.isEmpty)
            XCTAssertEqual(AnnouncementCategory(rawValue: c.rawValue), c)
        }
        // Older feed files keep decoding.
        let old = #"{"id":"x","date":0,"category":"warning","title":"t","spokenText":"s","detailText":"","mode":"speak","tone":"none","priority":5,"canInterrupt":false,"notify":true}"#
        XCTAssertNoThrow(try JSONDecoder().decode(Announcement.self, from: Data(old.utf8)))
        XCTAssertTrue(ToneID.builtIn.contains(.road))
        XCTAssertFalse(ToneSynth.samples(.road).isEmpty)
        XCTAssertEqual(ToneID.road.label, "Road chime")
    }
}

/// Spec 27: the core check's message never delays anything else, whatever the priorities are.
final class CoreCheckGivesWayTests: XCTestCase {
    private func a(_ id: String, _ c: AnnouncementCategory, _ p: Int, core: Bool = false) -> Announcement {
        Announcement(id: id, date: Date(timeIntervalSince1970: 0), category: c, title: id, spokenText: id, priority: p, kind: core ? Announcement.coreCheckKind : nil)
    }

    private func order(_ list: [Announcement]) -> [String] {
        var q: [Announcement] = []
        for x in list { q.insert(x, at: Announcement.place(of: x, in: q)) }
        return q.map(\.id)
    }

    func testOrder() {
        let core = a("core", .stormTrack, 7, core: true), tornado = a("tornado", .warning, 9), low = a("low", .update, 2), report = a("report", .report, 4)
        XCTAssertEqual(order([core, tornado, low]), ["tornado", "low", "core"])
        XCTAssertEqual(order([core, tornado, low, report]), ["tornado", "report", "low", "core"])
        XCTAssertEqual(order([report, low, tornado, core]), ["tornado", "report", "low", "core"])
        XCTAssertEqual(order([core, a("marked", .system, 1), a("core 2", .stormTrack, 7, core: true)]), ["marked", "core", "core 2"])
        // Without a core check nothing changes: by priority, then first come.
        XCTAssertEqual(order([report, a("b", .warning, 4), tornado, low]), ["tornado", "report", "b", "low"])
        XCTAssertTrue(core.givesWay && !tornado.givesWay)
        XCTAssertFalse(a("other radar", .stormTrack, 7).givesWay)
    }
}
