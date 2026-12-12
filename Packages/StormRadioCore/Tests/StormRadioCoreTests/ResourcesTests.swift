import XCTest
@testable import StormRadioCore

/// Serves canned NWS API responses by URL path.
final class StubFetcher: HTTPFetching, @unchecked Sendable {
    var routes: [String: String] = [:]
    private let lock = NSLock()

    func set(_ path: String, _ body: String) {
        lock.lock(); routes[path] = body; lock.unlock()
    }

    func get(_ url: URL, headers: [String: String]) async throws -> Data {
        lock.lock(); defer { lock.unlock() }
        let path = url.path.hasPrefix("/points/") ? "/points" : url.path
        guard let body = routes[path] else { throw HTTPError(status: 404, url: url) }
        return Data(body.utf8)
    }
}

final class ResourcesTests: XCTestCase {
    // MARK: Links

    func testLinksFillInWhereYouAre() {
        let info = PointInfo(point: GeoPoint(lat: 35.22, lon: -97.44), cwa: "OUN", countyUGC: "OKC027", zoneUGC: "OKZ029",
                             state: "OK", city: "Norman", timeZone: "America/Chicago", officeName: nil, radarStation: "KTLX")
        let ctx = LinkContext(point: nil, info: info)
        XCTAssertEqual(ctx.county?.shortName, "Cleveland")
        func url(_ id: String) -> String? {
            ResourceLinks.builtIn.first { $0.id == id }.flatMap { ResourceLinks.resolve($0, ctx) }?.absoluteString
        }
        XCTAssertEqual(url("nws-office"), "https://www.weather.gov/oun")
        XCTAssertEqual(url("nws-forecast"), "https://forecast.weather.gov/MapClick.php?lat=35.2200&lon=-97.4400")
        XCTAssertEqual(url("nws-radar"), "https://radar.weather.gov/station/KTLX/standard")
        XCTAssertEqual(url("broadcastify-state"), "https://www.broadcastify.com/listen/stid/40")
        XCTAssertEqual(url("spc-md"), "https://www.spc.noaa.gov/products/md/")
        let office = ResourceLinks.builtIn.first { $0.id == "nws-office" }!
        XCTAssertEqual(ResourceLinks.title(office, ctx), "NWS OUN office page")

        // Without a location, links that need one aren't offered.
        let none = LinkContext()
        XCTAssertNil(ResourceLinks.resolve(office, none))
        XCTAssertNotNil(ResourceLinks.resolve(ResourceLinks.builtIn.first { $0.id == "spc-md" }!, none))

        // Your own link templates; unknown {braces} are left alone and values are URL-encoded.
        let mine = ResourceLink(title: "My county EM", url: "https://example.com/em?county={county}&st={state}&x={notaplaceholder}")
        var leFlore = ctx
        leFlore.county = CountyDirectory.county(fips: "40079")
        XCTAssertEqual(ResourceLinks.resolve(mine, leFlore)?.absoluteString, "https://example.com/em?county=Le%20Flore&st=OK&x=%7Bnotaplaceholder%7D")
    }

    func testIEMEventPage() {
        var a = WeatherAlert(id: "x", event: "Tornado Warning")
        a.vtec = [VTEC(productClass: "O", action: .new, office: "KTSA", phenomena: "TO", significance: "W", eventNumber: 33,
                       begin: date("2024-05-07T02:20:00Z"), end: date("2024-05-07T03:00:00Z"))]
        XCTAssertEqual(ResourceLinks.iemEventPage(a)?.absoluteString,
                       "https://mesonet.agron.iastate.edu/vtec/?wfo=KTSA&phenomena=TO&significance=W&eventid=0033&year=2024")
        XCTAssertNil(ResourceLinks.iemEventPage(WeatherAlert(id: "y", event: "Special Weather Statement")))
    }

    // MARK: Hazardous weather outlook

    func testTulsaOutlook() throws {
        let hwo = HazardousWeatherOutlook.parse(try Fixture.text("hwo_tsa.txt"), office: "TSA", id: "h1", issued: Date())
        XCTAssertEqual(hwo.segments.count, 1)
        let seg = try XCTUnwrap(hwo.segment(for: ["OKZ060"]))
        XCTAssertTrue(seg.ugc.contains("OKZ060"))
        XCTAssertTrue(seg.ugc.contains("ARZ001"))
        XCTAssertEqual(seg.dayOnePeriod, "Tonight")
        XCTAssertEqual(seg.spotter, "Spotter Activation Not Expected.")
        XCTAssertFalse(seg.spotterActivation)
        XCTAssertEqual(seg.laterPeriod, "Monday through Saturday")
        XCTAssertFalse(seg.dayOne.joined().contains("SPOTTER"), "spotter statement is pulled out of day one")
        XCTAssertFalse(seg.later.joined().contains("weather.gov"), "web addresses aren't read")

        let spoken = hwo.spoken(for: ["OKZ060"], officeName: "Tulsa")
        XCTAssertTrue(spoken.hasPrefix("Hazardous weather outlook from the National Weather Service in Tulsa. Day one, tonight. Poor visibility. Risk, Limited. Area, Northwest Arkansas and Far Northeast Oklahoma. Onset, Late Tonight. Clearing skies"), spoken)
        XCTAssertTrue(spoken.contains("Spotter Activation Not Expected."), spoken)
        XCTAssertTrue(spoken.contains("Days two through seven, Monday through Saturday. Monday through Wednesday, High Wind Potential. Thursday, Thunderstorm Potential, Heavy Rain Potential. Friday and Saturday, No Hazards. South winds"), spoken)
        XCTAssertFalse(spoken.contains("..."), spoken)
        let summary = hwo.summary(for: ["OKZ060"], officeName: "Tulsa")
        XCTAssertTrue(summary.hasPrefix("New hazardous weather outlook from the National Weather Service in Tulsa. Tonight: Poor visibility. Risk, Limited. Area, Northwest Arkansas and Far Northeast Oklahoma. Onset, Late Tonight."), summary)
        XCTAssertTrue(summary.hasSuffix("Spotter Activation Not Expected."), summary)
    }

    func testOutlookWithSeveralAreas() throws {
        let hwo = HazardousWeatherOutlook.parse(try Fixture.text("hwo_ilx.txt"), office: "ILX", id: "h", issued: Date())
        XCTAssertEqual(hwo.segments.count, 3)
        // Champaign (ILZ044) is in the second part, which has the wind gusts.
        let seg = try XCTUnwrap(hwo.segment(for: ["ILZ044", "ILC019"]))
        XCTAssertTrue(seg.dayOne.first?.hasPrefix("Wind gusts of 30 to 40 mph") ?? false, "\(seg.dayOne)")
        XCTAssertEqual(seg.spotter, "Spotter activation is not anticipated tonight.")
        XCTAssertEqual(seg.forArea, "This Hazardous Weather Outlook is for central Illinois, east central Illinois and west central Illinois.")
        // Somewhere not covered falls back to the first part.
        XCTAssertEqual(hwo.segment(for: ["TXZ001"])?.ugc.first, "ILZ027")
    }

    func testOutlookVariants() throws {
        let ffc = HazardousWeatherOutlook.parse(try Fixture.text("hwo_ffc.txt"), office: "FFC", id: "f", issued: Date())
        XCTAssertEqual(ffc.segments.first?.dayOnePeriod, "This Afternoon and Tonight")
        XCTAssertFalse(ffc.segments.first?.spotterActivation ?? true, "'not requested but spotters are encouraged' isn't an activation")
        let lub = HazardousWeatherOutlook.parse(try Fixture.text("hwo_lub.txt"), office: "LUB", id: "l", issued: Date())
        XCTAssertNil(lub.segments.first?.spotter)
        XCTAssertEqual(lub.segments.first?.dayOne, ["No hazardous weather is expected at this time."])

        let expected = HazardousWeatherOutlook.spotterActivationExpected
        XCTAssertTrue(expected("Spotter activation may be needed this afternoon and evening."))
        XCTAssertTrue(expected("Spotter activation is expected tonight."))
        XCTAssertTrue(expected("Spotters should be prepared to activate this evening."))
        XCTAssertFalse(expected("SKYWARN spotter activation will not be needed."))
        XCTAssertFalse(expected("Spotter activation is not anticipated at this time."))
        XCTAssertFalse(expected("Spotter Activation Not Expected."))
        XCTAssertFalse(expected(nil))
    }

    /// New outlooks are silent by default, but "spotters may be needed" is spoken.
    func testMonitorAnnouncesSpotterActivation() async throws {
        let stub = StubFetcher()
        stub.set("/points", """
        {"properties":{"cwa":"TSA","county":"https://api.weather.gov/zones/county/OKC143","forecastZone":"https://api.weather.gov/zones/forecast/OKZ060",
        "timeZone":"America/Chicago","radarStation":"KINX","relativeLocation":{"properties":{"city":"Tulsa","state":"OK"}}}}
        """)
        stub.set("/products/types/AFD/locations/TSA", #"{"@graph":[]}"#)
        let now = Date()
        let iso = ISO8601DateFormatter()
        func list(_ id: String, minutesAgo: Double) -> String {
            #"{"@graph":[{"id":"\#(id)","issuanceTime":"\#(iso.string(from: now.addingTimeInterval(-minutesAgo * 60)))","issuingOffice":"KTSA"}]}"#
        }
        func product(_ text: String) -> String {
            let data = try! JSONSerialization.data(withJSONObject: ["productText": text])
            return String(decoding: data, as: UTF8.self)
        }
        let text = try Fixture.text("hwo_tsa.txt")
        stub.set("/products/types/HWO/locations/TSA", list("h1", minutesAgo: 30))
        stub.set("/products/h1", product(text))

        let monitor = StormMonitor(settings: .defaults, client: WeatherClient(fetcher: stub))
        _ = await monitor.updateLocation(GeoPoint(lat: 36.15, lon: -95.99), now: now)
        let first = await monitor.pollAFD(now: now)
        XCTAssertTrue(first.isEmpty, "the first outlook seen is just remembered")
        let hwoCount = await monitor.hwos.count
        XCTAssertEqual(hwoCount, 1)

        // A routine update: silent (feed only).
        stub.set("/products/types/HWO/locations/TSA", list("h2", minutesAgo: 5))
        stub.set("/products/h2", product(text))
        let routine = await monitor.pollAFD(now: now)
        XCTAssertEqual(routine.count, 1)
        XCTAssertEqual(routine.first?.mode, .notifyOnly)
        XCTAssertEqual(routine.first?.title, "Hazardous weather outlook · NWS Tulsa")

        // Spotters may be needed: spoken.
        stub.set("/products/types/HWO/locations/TSA", list("h3", minutesAgo: 2))
        stub.set("/products/h3", product(text.replacingOccurrences(of: "Spotter Activation Not Expected.", with: "Spotter activation may be needed Thursday evening.")))
        let spotter = await monitor.pollAFD(now: now)
        XCTAssertEqual(spotter.first?.mode, .speak)
        XCTAssertEqual(spotter.first?.title, "Spotters may be needed · NWS Tulsa")
        XCTAssertTrue(spotter.first?.spokenText.hasSuffix("Spotter activation may be needed Thursday evening.") ?? false)

        let read = await monitor.hwoAnnouncement(now: now)
        XCTAssertTrue(read.spokenText.hasPrefix("Hazardous weather outlook from the National Weather Service in Tulsa."), read.spokenText)
    }

    // MARK: Connection & sunset

    func testConnectionWatch() {
        var w = ConnectionWatch()
        let start = date("2024-05-07T01:00:00Z")
        // Fine while data keeps coming.
        XCTAssertNil(w.check(lastSuccess: start.addingTimeInterval(30), startedAt: start, now: start.addingTimeInterval(60), minutes: 3))
        // Three minutes without data: one warning, not repeated.
        let lost = w.check(lastSuccess: start.addingTimeInterval(30), startedAt: start, now: start.addingTimeInterval(220), minutes: 3)
        XCTAssertEqual(lost?.title, "No connection to the N W S")
        XCTAssertEqual(lost?.spokenText, "Ultimate Chase hasn't been able to download alerts for 3 minutes. You may not hear new warnings until the connection comes back.")
        XCTAssertNil(w.check(lastSuccess: start.addingTimeInterval(30), startedAt: start, now: start.addingTimeInterval(400), minutes: 3))
        // Back: one "restored".
        let back = w.check(lastSuccess: start.addingTimeInterval(580), startedAt: start, now: start.addingTimeInterval(590), minutes: 3)
        XCTAssertEqual(back?.spokenText, "Connection restored after about 9 minutes. Alerts are up to date.")
        XCTAssertNil(w.check(lastSuccess: start.addingTimeInterval(610), startedAt: start, now: start.addingTimeInterval(620), minutes: 3))
        // Off.
        var off = ConnectionWatch()
        XCTAssertNil(off.check(lastSuccess: nil, startedAt: start, now: start.addingTimeInterval(3600), minutes: 0))
        // Never connected since monitoring started counts from the start, not from an old success.
        var fresh = ConnectionWatch()
        XCTAssertNil(fresh.check(lastSuccess: start.addingTimeInterval(-7200), startedAt: start, now: start.addingTimeInterval(60), minutes: 3))
    }

    func testSunTimes() {
        let tz = TimeZone(identifier: "America/Chicago")!
        let norman = GeoPoint(lat: 35.22, lon: -97.44)
        func local(_ d: Date?) -> String {
            let f = DateFormatter()
            f.timeZone = tz
            f.dateFormat = "HH:mm"
            return d.map(f.string(from:)) ?? "-"
        }
        func minutes(_ hhmm: String) -> Int { let p = hhmm.split(separator: ":").compactMap { Int($0) }; return p[0] * 60 + p[1] }
        // Oklahoma City almanac: May 6, 2024 sunrise 6:29, sunset 8:20 (CDT); Dec 21, 2024 sunrise 7:32, sunset 5:20 (CST).
        let may = SunTimes.day(date("2024-05-06T17:00:00Z"), at: norman, timeZone: tz)
        XCTAssertLessThanOrEqual(abs(minutes(local(may.sunrise)) - minutes("06:29")), 4, local(may.sunrise))
        XCTAssertLessThanOrEqual(abs(minutes(local(may.sunset)) - minutes("20:20")), 4, local(may.sunset))
        let dec = SunTimes.day(date("2024-12-21T18:00:00Z"), at: norman, timeZone: tz)
        XCTAssertLessThanOrEqual(abs(minutes(local(dec.sunrise)) - minutes("07:32")), 4, local(dec.sunrise))
        XCTAssertLessThanOrEqual(abs(minutes(local(dec.sunset)) - minutes("17:20")), 4, local(dec.sunset))
        // After sunset, the next one is tomorrow's.
        let late = date("2024-05-07T03:00:00Z") // 10 PM CDT May 6
        let next = SunTimes.nextSunset(after: late, at: norman, timeZone: tz)!
        XCTAssertGreaterThan(next.timeIntervalSince(late), 20 * 3600)
        // Polar night.
        XCTAssertNil(SunTimes.day(date("2024-12-21T18:00:00Z"), at: GeoPoint(lat: 71.29, lon: -156.79), timeZone: TimeZone(identifier: "America/Anchorage")!).sunset)
    }

    func testSunsetReminder() async {
        var settings = AppSettings.defaults
        settings.profiles[0].sunsetReminderMinutes = 30
        settings.profiles[0].location = LocationSettings(mode: .fixed, fixedPoint: GeoPoint(lat: 35.22, lon: -97.44))
        let monitor = StormMonitor(settings: settings, client: WeatherClient(fetcher: StubFetcher()))
        await monitor.setTimeZone(TimeZone(identifier: "America/Chicago")!)
        let sunset = SunTimes.day(date("2024-05-06T17:00:00Z"), at: GeoPoint(lat: 35.22, lon: -97.44), timeZone: TimeZone(identifier: "America/Chicago")!).sunset!
        let early = await monitor.sunsetReminder(now: sunset.addingTimeInterval(-45 * 60))
        XCTAssertNil(early)
        let due = await monitor.sunsetReminder(now: sunset.addingTimeInterval(-30 * 60))
        XCTAssertEqual(due?.spokenText.hasPrefix("Sunset in 30 minutes, at 8:"), true, due?.spokenText ?? "nil")
        let again = await monitor.sunsetReminder(now: sunset.addingTimeInterval(-20 * 60))
        XCTAssertNil(again, "once per sunset")
    }
}
