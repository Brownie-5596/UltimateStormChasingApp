import XCTest
@testable import StormRadioCore

final class OfficeFeedTests: XCTestCase {
    func testOfficeTable() {
        XCTAssertEqual(NWSOffices.office("OUN")?.city, "Norman")
        XCTAssertEqual(NWSOffices.office("KTSA")?.id, "TSA")
        XCTAssertEqual(NWSOffices.icao("AFC"), "PAFC")
        XCTAssertEqual(NWSOffices.icao("SJU"), "TJSJ")
        XCTAssertEqual(NWSOffices.shortID("KOUN"), "OUN")
        XCTAssertEqual(CountyDirectory.county(fips: "40027")?.offices, ["OUN"])
        XCTAssertEqual(CountyDirectory.county(fips: "12087")?.offices, ["KEY", "MFL"])
        // Around Norman: Norman's office first, then the neighbors whose counties are close.
        let near = NWSOffices.covering(GeoPoint(lat: 35.22, lon: -97.44), miles: 100)
        XCTAssertEqual(near.first, "OUN")
        XCTAssertTrue(near.contains("TSA"))
        XCTAssertFalse(near.contains("DMX"))
    }

    func testDamageSurvey() throws {
        let text = try Fixture.text("pns_tsa_barnsdall.txt")
        let s = try XCTUnwrap(DamageSurvey.parse(text))
        XCTAssertEqual(s.title, "NWS Damage Survey for 5/6-7/2024 Tornado Event - Update 1")
        let barnsdall = try XCTUnwrap(s.events.first)
        XCTAssertEqual(barnsdall.name, "BARNSDALL / BARTLESVILLE TORNADO")
        XCTAssertEqual(barnsdall.rating, "EF4")
        XCTAssertEqual(barnsdall.peakWind, "165 to 175 mph")
        XCTAssertEqual(barnsdall.pathLength, "39.1 miles")
        XCTAssertEqual(barnsdall.fatalities, "1")
        XCTAssertEqual(barnsdall.startLocation, "4 NE Osage / Osage County / OK")
        XCTAssertEqual(barnsdall.startPoint, GeoPoint(lat: 36.3304, lon: -96.3559))
        XCTAssertEqual(barnsdall.endPoint, GeoPoint(lat: 36.7747, lon: -95.9292))
        XCTAssertTrue(barnsdall.summary?.hasPrefix("This tornado developed just north of County Road 1701") ?? false)
        XCTAssertGreaterThan(s.events.count, 3)

        let spoken = s.spoken(officeName: "Tulsa")
        XCTAssertTrue(spoken.hasPrefix("Damage survey from the National Weather Service in Tulsa, for the May 6 and 7 tornado event, update 1. Barnsdall and Bartlesville Tornado, rated E F 4, peak winds 165 to 175 miles per hour, path length 39.1 miles, 1 fatality. From 4 miles northeast of Osage, Osage County to 1 mile south-southeast of Dewey, Washington County."), spoken)

        let small = try XCTUnwrap(DamageSurvey.parse(try Fixture.text("pns_tsa_0508.txt")))
        XCTAssertEqual(small.events.map(\.rating), ["EF1", "EF1"])
        XCTAssertEqual(small.shortSummary, "2 tornadoes: EF1, EF1")
        XCTAssertNil(DamageSurvey.parse(try Fixture.text("sps_oun.txt")))
    }

    func testSummaries() throws {
        // Damage survey
        var pns = OfficeProduct(id: "p", code: "PNS", name: "Public Information Statement", office: "TSA", issued: Date())
        pns.setText(try Fixture.text("pns_tsa_0508.txt"))
        XCTAssertEqual(pns.title, "Damage survey: 2 tornadoes: EF1, EF1")
        XCTAssertEqual(pns.summary, "NWS Damage Survey for 5/8/2024 Tornado Event")

        // Special weather statement: its headline
        var sps = OfficeProduct(id: "s", code: "SPS", name: "Special Weather Statement", office: "OUN", issued: Date())
        sps.setText(try Fixture.text("sps_oun.txt"))
        XCTAssertEqual(sps.summary, "A strong thunderstorm will impact portions of southwestern Garvin, northeastern Stephens, northwestern Carter and west central Murray Counties through 115 AM CDT")

        // Severe weather statement: expiring warning, shouting headline made readable
        var svs = OfficeProduct(id: "v", code: "SVS", name: "Severe Weather Statement", office: "TSA", issued: Date())
        svs.setText(try Fixture.text("svs_tsa.txt"))
        XCTAssertEqual(svs.title, "Severe Thunderstorm Warning expiring")
        XCTAssertEqual(svs.summary, "The severe thunderstorm warning for southwestern Crawford, northwestern Sebastian, southeastern Sequoyah and northeastern Le Flore counties will expire at 345 AM CDT")

        // Local storm report
        var lsr = OfficeProduct(id: "l", code: "LSR", name: "Local Storm Report", office: "TSA", issued: Date())
        lsr.setText(try Fixture.text("lsr_tsa.txt"))
        XCTAssertEqual(lsr.title, "Thunderstorm wind damage")
        XCTAssertEqual(lsr.summary, "Thunderstorm wind damage · Crosses, Madison County AR (Public). Extensive tree damage or trees downed in the Crosses area. Some trees downed onto a home. Possible tornado.")

        // Watch county notification
        var wcn = OfficeProduct(id: "w", code: "WCN", name: "Watch County Notification", office: "OUN", issued: Date())
        wcn.setText(try Fixture.text("wcn_oun.txt"))
        XCTAssertEqual(wcn.title, "Tornado Watch 193 cancelled for some counties")
    }

    func testLSRColumns() throws {
        let r = try XCTUnwrap(OfficeFeed.lsrReports(try Fixture.text("lsr_tsa.txt")).first)
        XCTAssertEqual(r.time, "0315 AM")
        XCTAssertEqual(r.event, "Tstm Wnd Dmg")
        XCTAssertEqual(r.place, "Crosses")
        XCTAssertEqual(r.county, "Madison")
        XCTAssertEqual(r.state, "AR")
        XCTAssertEqual(r.source, "Public")
        XCTAssertEqual(OfficeFeed.magnitudeText("M1.75 INCH"), "1.75 inch (measured)")
    }

    func testKinds() {
        XCTAssertEqual(OfficeProductKind.kind(for: "tor"), .warnings)
        XCTAssertEqual(OfficeProductKind.kind(for: "PNS"), .publicInfo)
        XCTAssertNil(OfficeProductKind.kind(for: "TAF"))
        XCTAssertTrue(OfficeFeed.allCodes.contains("LSR"))
    }

    /// The feed lists products from nearby offices, loads their text, and speaks new damage surveys.
    func testMonitorFeed() async throws {
        let stub = StubFetcher()
        stub.set("/points", """
        {"properties":{"cwa":"TSA","county":"https://api.weather.gov/zones/county/OKC143","forecastZone":"https://api.weather.gov/zones/forecast/OKZ060",
        "timeZone":"America/Chicago","radarStation":"KINX","relativeLocation":{"properties":{"city":"Tulsa","state":"OK"}}}}
        """)
        let now = Date()
        let iso = ISO8601DateFormatter()
        func entry(_ id: String, _ code: String, _ name: String, minutesAgo: Double) -> String {
            #"{"id":"\#(id)","issuanceTime":"\#(iso.string(from: now.addingTimeInterval(-minutesAgo * 60)))","issuingOffice":"KTSA","productCode":"\#(code)","productName":"\#(name)"}"#
        }
        func product(_ text: String) -> String {
            String(decoding: try! JSONSerialization.data(withJSONObject: ["productText": text]), as: UTF8.self)
        }
        stub.set("/products", #"{"@graph":[\#(entry("sps1", "SPS", "Special Weather Statement", minutesAgo: 10))]}"#)
        stub.set("/products/sps1", product(try Fixture.text("sps_oun.txt")))
        var settings = AppSettings.defaults
        settings.profiles[0].hwo.damageSurveyMode = .speak
        let monitor = StormMonitor(settings: settings, client: WeatherClient(fetcher: stub))
        _ = await monitor.updateLocation(GeoPoint(lat: 36.15, lon: -95.99), now: now)
        let first = await monitor.pollOfficeFeed(now: now)
        XCTAssertTrue(first.isEmpty)
        let offices = await monitor.feedOffices
        XCTAssertEqual(offices.first, "TSA")
        var items = await monitor.officeProducts
        XCTAssertEqual(items.count, 1)
        XCTAssertNotNil(items.first?.summary)

        stub.set("/products", #"{"@graph":[\#(entry("pns1", "PNS", "Public Information Statement", minutesAgo: 2)),\#(entry("sps1", "SPS", "Special Weather Statement", minutesAgo: 10))]}"#)
        stub.set("/products/pns1", product(try Fixture.text("pns_tsa_0508.txt")))
        let second = await monitor.pollOfficeFeed(now: now)
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second.first?.title, "Damage survey · NWS Tulsa: 2 tornadoes: EF1, EF1")
        XCTAssertTrue(second.first?.spokenText.contains("Dotyville Oklahoma Tornado, rated E F 1, peak winds 90 to 100 miles per hour") ?? false, second.first?.spokenText ?? "")
        items = await monitor.officeProducts
        XCTAssertEqual(items.map(\.id), ["pns1", "sps1"])
    }
}
