import XCTest
@testable import StormRadioCore

/// Winter check (spec 24): county-based winter alerts, from messages api.weather.gov served on December 22, 2026.
final class WinterAlertsTests: XCTestCase {
    let central = TimeZone(identifier: "America/Chicago")!
    let before = date("2026-12-22T18:00:00Z")   // noon CST
    let after = date("2026-12-22T20:26:00Z")    // 2:26 PM CST, a minute after the upgrade
    let you = GeoPoint(lat: 43.1, lon: -93.8)

    /// Answers the location lookup with a zone, and alerts with whatever is set.
    final class Fetcher: HTTPFetching, @unchecked Sendable {
        var zone: String
        var alerts: Result<Data, Error>
        var backup: Result<Data, Error> = .failure(URLError(.timedOut))
        var zoneCalls = 0
        init(zone: String, alerts: Data) { self.zone = zone; self.alerts = .success(alerts) }
        func get(_ url: URL, headers: [String: String]) async throws -> Data {
            if url.host == "mesonet.agron.iastate.edu" { return try backup.get() }
            if url.path.hasPrefix("/points") {
                return Data(#"{"properties":{"cwa":"DMX","forecastZone":"https://api.weather.gov/zones/forecast/\#(zone)","timeZone":"America/Chicago","relativeLocation":{"properties":{"city":"Somewhere","state":"IA"}}}}"#.utf8)
            }
            if url.path.hasPrefix("/alerts") { return try alerts.get() }
            zoneCalls += 1
            throw HTTPError(status: 503, url: url)
        }
    }

    func monitor(_ f: Fetcher) async -> StormMonitor {
        let m = StormMonitor(settings: .defaults, client: WeatherClient(fetcher: f))
        await m.setTimeZone(central)
        _ = await m.updateLocation(you, now: before)
        return m
    }

    // MARK: Which messages count

    func testReplacedMessagesDoNotCount() throws {
        let raw = try Fixture.alerts("dmx_winter_2_upgrade.json")
        let live = AlertSegments.inEffect(raw, now: after.addingTimeInterval(5 * 3600))
        func events(_ zone: String) -> [String] { live.filter { $0.ugc.contains(zone) }.map(\.event).sorted() }
        XCTAssertEqual(events("IAZ004"), ["Blizzard Warning"], "the morning's winter storm warning was replaced")
        XCTAssertEqual(events("IAZ007"), ["Blizzard Warning"], "an upgrade message isn't a warning")
        XCTAssertEqual(events("IAZ039"), ["Winter Storm Warning"], "upgraded from an advisory")
        XCTAssertEqual(events("IAZ057"), ["Winter Storm Warning"])
        XCTAssertEqual(events("IAZ062"), ["Winter Weather Advisory"])
        XCTAssertTrue(AlertSegments.inEffect(raw, now: date("2026-12-24T12:00:01Z")).isEmpty, "all over at 6 AM Thursday")
    }

    func testPartlyReplacedMessageKeepsItsOtherCounties() throws {
        var old = try XCTUnwrap(Fixture.alerts("dmx_winter_1_before.json").first)
        old.expires = after.addingTimeInterval(3600)
        let new = try Fixture.alerts("dmx_winter_2_upgrade.json").filter { $0.primaryVTEC?.action == .exb }
        let kept = try XCTUnwrap(AlertSegments.resolve([old] + new, now: after).first { $0.id == old.id })
        XCTAssertEqual(kept.ugc.count, 13)
        XCTAssertFalse(kept.ugc.contains("IAZ057"))
        XCTAssertEqual(kept.areaNames.count, 13)
        XCTAssertEqual(kept.affectedZones.count, 13)
    }

    // MARK: Upgrades

    func testUpgradeToBlizzardIsSpokenAndTheRestOfTheWarningGoesOn() async throws {
        // Two counties share one winter storm warning; only the first is upgraded.
        for (zone, blizzard) in [("IAZ007", true), ("IAZ027", false)] {
            let all = try Fixture.alerts("dmx_winter_2_upgrade.json")
            // The state before: the same event covering both.
            var old = try XCTUnwrap(all.first { $0.primaryVTEC?.action == .con && $0.ugc.contains("IAZ027") })
            old.id = "before"
            old.sent = date("2026-12-22T17:00:00Z")
            old.ugc += ["IAZ007", "IAZ017"]
            let f = Fetcher(zone: zone, alerts: Data(#"{"features":[]}"#.utf8))
            let m = await monitor(f)
            _ = await m.pollAlerts(now: before)
            let first = await m.process(alerts: [old], now: before.addingTimeInterval(30))
            XCTAssertEqual(first.map(\.kind), ["Winter Storm Warning"], zone)

            let out = await m.process(alerts: all.filter { $0.event != "Winter Weather Advisory" }, now: after)
            let said = out.map(\.spokenText).joined(separator: " | ")
            if blizzard {
                XCTAssertTrue(said.contains("The winter storm warning over your location has been upgraded to a blizzard warning."), said)
                XCTAssertTrue(out.contains { $0.category == .warning && $0.kind == "Blizzard Warning" }, said)
                XCTAssertTrue(said.contains("in effect from midnight tonight until 6:00 AM Thursday"), said)
                XCTAssertFalse(said.contains("You have left"), said)
            } else {
                XCTAssertFalse(said.contains("upgraded"), said)
                let infos = await m.activeAlertInfos(now: after)
                XCTAssertTrue(infos.contains { $0.alert.event == "Winter Storm Warning" && $0.inside }, "still in effect here")
            }
        }
    }

    func testWholeEventUpgraded() throws {
        let t = AlertTracker()
        let all = try Fixture.alerts("dmx_winter_2_upgrade.json")
        let upg = try XCTUnwrap(all.first { $0.vtec.first?.action == .upg && $0.event == "Winter Storm Warning" })
        var old = upg
        old.id = "before"
        old.sent = date("2026-12-22T10:00:00Z")
        old.vtec[0].action = .new
        _ = t.ingest([old], now: before)
        let life = t.ingest([upg] + all.filter { $0.event == "Blizzard Warning" }, now: after)
        XCTAssertTrue(life.contains { if case .upgraded("KDMX.WS.W.0002", "Blizzard Warning") = $0 { return true }; return false }, "\(life)")
        XCTAssertTrue(t.event("KDMX.WS.W.0002")?.ended ?? false)
    }

    func testWarningThatComesBackIsAnnouncedAgain() {
        let t = AlertTracker()
        var a = makeAlert(event: "Blizzard Warning", sent: before, minutes: 60)
        a.geometry = nil
        _ = t.ingest([a], now: before)
        // Runs out while there's no signal, but it had been extended.
        _ = t.ingest([], now: before.addingTimeInterval(4000))
        _ = t.ingest([], now: before.addingTimeInterval(4030))
        XCTAssertTrue(t.event(a.eventKey.replacingOccurrences(of: "ID:", with: ""))?.ended ?? false)
        var b = a
        b.id = "extended"
        b.sent = before.addingTimeInterval(3000)
        b.ends = before.addingTimeInterval(9000)
        b.vtec[0].action = .ext
        let life = t.ingest([b], now: before.addingTimeInterval(4060))
        guard case .issued = life.first else { return XCTFail("\(life)") }
    }

    // MARK: Your county's times

    func testTimesComeFromYourCounty() async throws {
        // One winter storm warning: until 6 PM Thursday in three counties, 3 PM Thursday in Pine County (MNZ038).
        for (zone, until) in [("MNZ038", "3:00 PM Thursday"), ("MNZ020", "6:00 PM Thursday")] {
            let f = Fetcher(zone: zone, alerts: Data(#"{"features":[]}"#.utf8))
            let m = await monitor(f)
            _ = await m.pollAlerts(now: before)
            f.alerts = .success(try Fixture.data("dlh_winter_segments.json"))
            let now = date("2026-12-22T22:35:00Z")
            let out = await m.pollAlerts(now: now)
            XCTAssertEqual(out.count, 1)
            XCTAssertTrue(out.first?.spokenText.contains("It is in effect from 6:00 AM Wednesday until \(until).") ?? false,
                          "\(zone): \(out.map(\.spokenText))")
        }
    }

    func testDayIsSaidOnlyWhenNeeded() {
        let ph = AlertPhraser(options: PhraseOptions(), template: .standard)
        let now = date("2026-12-23T01:00:00Z") // 7 PM CST Tuesday
        let ctx = AlertContext(reference: nil, now: now, timeZone: central)
        XCTAssertEqual(ph.dayClock(date("2026-12-23T03:00:00Z"), ctx), "9:00")
        XCTAssertEqual(ph.dayClock(date("2026-12-23T06:30:00Z"), ctx), "12:30 AM Wednesday")
        XCTAssertEqual(ph.dayClock(date("2026-12-23T06:00:00Z"), ctx), "midnight tonight")
        XCTAssertEqual(ph.dayClock(date("2026-12-24T06:00:00Z"), ctx), "midnight Wednesday night")
        XCTAssertEqual(ph.dayClock(date("2026-12-24T18:00:00Z"), ctx), "12:00 PM Thursday")
        XCTAssertEqual(ph.dayClock(date("2027-01-02T18:00:00Z"), ctx), "12:00 PM on January 2")
        // Mountain time in the western counties.
        let mt = AlertContext(reference: nil, now: now, timeZone: TimeZone(identifier: "America/Denver")!)
        XCTAssertEqual(ph.dayClock(date("2026-12-24T18:00:00Z"), mt), "11:00 AM Thursday")
        // A severe thunderstorm warning sounds the same as before.
        let svr = makeAlert(sent: now, minutes: 45)
        XCTAssertEqual(ph.expiresFragment(svr, ctx), "It expires in 45 minutes, at 7:45")
    }

    // MARK: Every winter type with the default rules

    func testDefaultRulesSpeakWinterWarnings() {
        let p = AppSettings.defaults.activeProfile
        for e in ["Blizzard Warning", "Winter Storm Warning", "Ice Storm Warning", "Snow Squall Warning", "High Wind Warning",
                  "Dust Storm Warning", "Special Weather Statement"] {
            let r = p.rule(for: e)
            XCTAssertTrue(r.enabled && r.mode.speaks, e)
        }
    }

    // MARK: Trouble reaching the servers

    func testOutlineBundledWithTheAppIsUsedUntilTheRealOneLoads() async throws {
        let f = Fetcher(zone: "XXZ001", alerts: Data(#"{"features":[]}"#.utf8))
        let m = await monitor(f)
        let box = GeoShape(ring: [GeoPoint(lat: 43, lon: -94), GeoPoint(lat: 43, lon: -93.5), GeoPoint(lat: 43.3, lon: -93.5), GeoPoint(lat: 43.3, lon: -94)])
        let far = GeoShape(ring: [GeoPoint(lat: 47, lon: -94), GeoPoint(lat: 47, lon: -93.5), GeoPoint(lat: 47.3, lon: -93.5), GeoPoint(lat: 47.3, lon: -94)])
        await m.setBundledOutlines { $0 == "MNZ038" ? box : far }
        _ = await m.pollAlerts(now: before)
        f.alerts = .success(try Fixture.data("dlh_winter_segments.json"))
        let out = await m.pollAlerts(now: date("2026-12-22T22:35:00Z"))
        XCTAssertTrue(out.first?.spokenText.contains("until 3:00 PM Thursday") ?? false, "\(out.map(\.spokenText))")
        XCTAssertEqual(f.zoneCalls, 1, "only the zone near you is downloaded")
    }

    func testBackupKeepsWinterWarningsAndTheirTimes() async throws {
        let f = Fetcher(zone: "MNZ038", alerts: try Fixture.data("dlh_winter_segments.json"))
        let m = await monitor(f)
        let now = date("2026-12-22T22:35:00Z")
        _ = await m.pollAlerts(now: now)
        f.alerts = .failure(HTTPError(status: 503, url: URL(string: "https://api.weather.gov")!))
        f.backup = .success(Data(#"{"features":[]}"#.utf8))
        for i in 1...4 { _ = await m.pollAlerts(now: now.addingTimeInterval(Double(i) * 40)) }
        let infos = await m.activeAlertInfos(now: now.addingTimeInterval(200))
        XCTAssertEqual(infos.count, 1)
        XCTAssertEqual(infos.first?.alert.endTime, date("2026-12-24T21:00:00Z"))
        let segments = await m.tracker.activeEvents.first?.activeMessages.count
        XCTAssertEqual(segments, 4)
    }

    func testAlertsRunOutWithNoSignal() async throws {
        let f = Fetcher(zone: "MNZ038", alerts: try Fixture.data("dlh_winter_segments.json"))
        let m = await monitor(f)
        _ = await m.pollAlerts(now: date("2026-12-22T22:35:00Z"))
        f.alerts = .failure(URLError(.notConnectedToInternet))
        let out = await m.pollAlerts(now: date("2026-12-24T21:01:00Z"))
        XCTAssertTrue(out.isEmpty)
        let infos = await m.activeAlertInfos(now: date("2026-12-24T21:01:00Z"))
        XCTAssertTrue(infos.isEmpty, "a warning past its end isn't shown as active")
    }

    func testBothServersTimingOutMeansNoSignal() async throws {
        let f = Fetcher(zone: "MNZ038", alerts: Data())
        f.alerts = .failure(URLError(.timedOut))
        let m = await monitor(f)
        _ = await m.pollAlerts(now: before)
        var p = await m.alertProblem
        XCTAssertEqual(p, .noInternet)
        // Shown as "no internet", but still retried in 5 seconds, then 15.
        let r = await m.alertRetryProblem
        XCTAssertEqual(AlertRetry.delay(after: r, failuresInARow: 1), 5)
        XCTAssertEqual(AlertRetry.delay(after: r, failuresInARow: 2), 15)
        // The backup answering with an error page still means the internet works.
        f.backup = .failure(HTTPError(status: 500, url: URL(string: "https://mesonet.agron.iastate.edu")!))
        _ = await m.pollAlerts(now: before.addingTimeInterval(60))
        p = await m.alertProblem
        XCTAssertEqual(p, .serverNotAnswering)
    }

    // MARK: Found in review

    func testCancellingAnotherCountyDoesNotEndYours() async throws {
        let old = try XCTUnwrap(Fixture.alerts("dmx_winter_1_before.json").first)
        let m = await monitor(Fetcher(zone: "IAZ004", alerts: Data(#"{"features":[]}"#.utf8)))
        _ = await m.pollAlerts(now: before)
        _ = await m.process(alerts: [old], now: before)
        var c = old
        c.id = "cancel"
        c.messageType = "Cancel"
        c.vtec[0].action = .can
        c.sent = date("2026-12-22T19:50:00Z")
        c.ugc = ["IAZ057"]
        // The old message was "good until" 2 PM CST; it's 2:05 PM.
        let now = date("2026-12-22T20:05:00Z")
        let said = await m.process(alerts: [old, c], now: now).map(\.spokenText).joined(separator: " ")
        XCTAssertFalse(said.contains("has been cancelled"), said)
        let infos = await m.activeAlertInfos(now: now)
        XCTAssertEqual(infos.map(\.inside), [true])
    }

    func testPartialCancellationIsSaidOnce() async throws {
        let base = try XCTUnwrap(Fixture.alerts("dmx_winter_2_upgrade.json").first { $0.primaryVTEC?.action == .con && $0.ugc.contains("IAZ027") })
        var old = base, cancel = base, rest = base
        old.id = "old"
        old.sent = before
        cancel.id = "cancel"
        cancel.messageType = "Cancel"
        cancel.vtec[0].action = .can
        cancel.ugc = ["IAZ028"]
        rest.id = "rest"
        rest.ugc.removeAll { $0 == "IAZ028" }
        let m = await monitor(Fetcher(zone: "IAZ027", alerts: Data(#"{"features":[]}"#.utf8)))
        _ = await m.pollAlerts(now: before)
        _ = await m.process(alerts: [old], now: before)
        var said = 0
        for k in 0...160 { said += await m.process(alerts: [rest, cancel], now: after.addingTimeInterval(Double(k) * 180)).count }
        XCTAssertEqual(said, 1, "eight hours with the same messages in the feed")
    }

    func testUpgradeMessageForOtherCountiesStillNamesYourLocation() async throws {
        // Emmet County (IAZ004) went to a blizzard warning, but the "upgraded" message lists other counties.
        let m = await monitor(Fetcher(zone: "IAZ004", alerts: Data(#"{"features":[]}"#.utf8)))
        _ = await m.pollAlerts(now: before)
        _ = await m.process(alerts: try Fixture.alerts("dmx_winter_1_before.json"), now: before)
        let said = await m.process(alerts: try Fixture.alerts("dmx_winter_2_upgrade.json"), now: after).map(\.spokenText)
        XCTAssertEqual(said.first, "The winter storm warning over your location has been upgraded to a blizzard warning.")
        XCTAssertEqual(said.count, 2, "\(said)")
    }

    func testScreenTimesShowTheDayWhenNotToday() {
        let now = date("2026-12-23T01:00:00Z") // 7 PM CST Tuesday
        XCTAssertEqual(ClockText.short(date("2026-12-23T03:00:00Z"), now: now, timeZone: central), "9:00 PM")
        XCTAssertEqual(ClockText.short(date("2026-12-24T12:00:00Z"), now: now, timeZone: central), "Thu 6:00 AM")
        XCTAssertEqual(ClockText.short(date("2027-01-02T18:00:00Z"), now: now, timeZone: central), "Jan 2, 12:00 PM")
    }

    func testLostMessageSaysWinterAlertsAreMissing() {
        let (_, text) = ConnectionWatch.lostMessage(minutes: 3, problem: .serverError(503), onBackup: true)
        XCTAssertTrue(text.contains("New blizzard, winter storm and other county-wide alerts won't come in until it's back."), text)
    }
}

/// Extreme Cold Warnings and Winter Storm Watches are spoken by default since settings version 2.
final class SpokenColdAndWatchTests: XCTestCase {
    private let events = ["Winter Storm Watch", "Extreme Cold Warning"]

    /// Settings as an older version saved them.
    private func old(_ change: (inout AppSettings) -> Void = { _ in }, version: Int? = 1) throws -> Data {
        var s = AppSettings.defaults
        for i in s.profiles.indices { for e in events { s.profiles[i].alertRules[e] = ProductCatalog.offBeforeVersion2 } }
        change(&s)
        var o = try XCTUnwrap(try JSONSerialization.jsonObject(with: try SettingsIO.encode(s)) as? [String: Any])
        o["schemaVersion"] = version
        return try JSONSerialization.data(withJSONObject: o)
    }

    private func rule(_ s: AppSettings, _ profile: String, _ event: String) -> ProductRule? {
        s.profiles.first { $0.id == profile }?.alertRules[event]
    }

    func testNewSettingsSpeakThem() {
        for e in events {
            XCTAssertEqual(rule(.defaults, "chase", e)?.enabled, true)
            XCTAssertEqual(rule(.defaults, "home", e)?.mode, .speak)
            XCTAssertEqual(rule(.defaults, "quiet", e)?.mode, .tone)
            XCTAssertEqual(rule(.defaults, "overnight", e)?.enabled, false)
        }
    }

    func testSavedSettingsGetThem() throws {
        for version in [1, nil] {
            let s = try SettingsIO.decode(try old(version: version))
            for e in events {
                XCTAssertEqual(rule(s, "chase", e), ProductCatalog.defaultRules[e])
                XCTAssertEqual(rule(s, "home", e)?.mode, .speak)
                XCTAssertEqual(rule(s, "quiet", e)?.mode, .tone)
                XCTAssertEqual(rule(s, "overnight", e)?.enabled, false)
            }
            var rest = s, want = AppSettings.defaults
            for i in rest.profiles.indices {
                for e in events { rest.profiles[i].alertRules[e] = nil; want.profiles[i].alertRules[e] = nil }
            }
            XCTAssertEqual(rest, want, "nothing else changes")
        }
    }

    func testYourOwnChoiceStays() throws {
        let mine = ProductRule(enabled: false, mode: .tone, maxDistanceMiles: 10, priority: 2)
        let s = try SettingsIO.decode(try old { $0.profiles[0].alertRules["Winter Storm Watch"] = mine })
        XCTAssertEqual(rule(s, "chase", "Winter Storm Watch"), mine)
        XCTAssertEqual(rule(s, "chase", "Extreme Cold Warning")?.enabled, true)
    }

    func testTurningThemOffLaterSticks() throws {
        var s = try SettingsIO.decode(try old())
        for e in events { s.profiles[0].alertRules[e] = ProductCatalog.offBeforeVersion2 }
        let back = try SettingsIO.decode(try SettingsIO.encode(s))
        XCTAssertEqual(back, s)
    }
}
