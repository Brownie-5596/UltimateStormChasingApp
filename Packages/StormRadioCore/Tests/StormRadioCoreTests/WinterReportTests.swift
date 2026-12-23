import XCTest
@testable import StormRadioCore

/// Winter storm reports (spec 24, lane 1A-2): the fixtures are trimmed from the live feeds of December 2026.
final class WinterReportTests: XCTestCase {
    private func lsr(_ type: String) throws -> [StormReport] {
        try ReportParsers.parseLSR(try Fixture.data("lsr_winter.json")).filter { $0.typeText == type }
    }

    private var phraser: ReportPhraser {
        var s = ReportSettings()
        s.saySource = false
        s.sayReporter = false
        return ReportPhraser(settings: s, phrasing: PhraseOptions())
    }

    func testLiveWinterTypesAndUnits() throws {
        XCTAssertEqual(try lsr("blizzard").first?.category, .snow)
        XCTAssertEqual(try lsr("blizzard").first?.shortTitle, "Blizzard")
        XCTAssertEqual(try lsr("snow squall").first?.shortTitle, "Snow squall")
        XCTAssertEqual(try lsr("snow").map(\.shortTitle), ["Snow, 0.3 in", "Snow, 29 in"])
        let ice = try XCTUnwrap(try lsr("freezing rain").first)
        XCTAssertEqual(ice.category, .snow, "freezing rain is ice, not heavy rain")
        XCTAssertEqual(ice.shortTitle, "Freezing rain, 0.25 in")
        let wind = try XCTUnwrap(try lsr("high sustained winds").first)
        XCTAssertEqual(wind.category, .windGust)
        XCTAssertEqual(wind.shortTitle, "58 mph sustained wind")
        let dust = try XCTUnwrap(try lsr("dust storm").first)
        XCTAssertEqual(dust.shortTitle, "Dust storm, visibility 0.25 mi")
    }

    func testSpokenAmounts() throws {
        let p = phraser
        let snow = try lsr("snow")
        XCTAssertEqual(p.whatPhrase(snow[1]), "29 inches of snow")
        XCTAssertEqual(p.whatPhrase(try XCTUnwrap(try lsr("freezing rain").first)), "quarter inch of freezing rain")
        let wind = try XCTUnwrap(try lsr("high sustained winds").first)
        XCTAssertEqual(p.whatPhrase(wind), "sustained winds of 58 miles per hour")
        XCTAssertTrue(p.compose(wind, from: nil, now: wind.eventTime).contains("were"))
        var r = snow[0]
        r.typeText = "blowing snow"
        r.magnitude = 0.25
        r.unit = "Mile"
        XCTAssertEqual(p.whatPhrase(r), "blowing snow with visibility a quarter mile")
        r = snow[0]
        r.magnitude = 1.5
        XCTAssertEqual(p.whatPhrase(r), "1 and a half inches of snow")
        XCTAssertEqual(p.title(r, from: nil), "Snow, 1.5 in")
    }

    func testTrace() {
        var r = StormReport(id: "t", source: .nwsLSR, category: .snow, typeText: "snow", magnitude: 0.0001, unit: "inch",
                            point: GeoPoint(lat: 47, lon: -97), eventTime: Date())
        XCTAssertEqual(r.shortTitle, "Snow, trace")
        XCTAssertEqual(phraser.whatPhrase(r), "a trace of snow")
        r.typeText = "freezing rain"
        r.magnitude = 0.03
        XCTAssertEqual(r.shortTitle, "Freezing rain, 0.03 in", "thin ice still matters")
    }

    func testKnotsBecomeMph() {
        let r = StormReport(id: "k", source: .nwsLSR, category: .windGust, typeText: "marine thunderstorm wind", magnitude: 50, unit: "KTS",
                            point: GeoPoint(lat: 47, lon: -92), eventTime: Date())
        XCTAssertEqual(r.shortTitle, "58 mph gust")
    }

    func testLiveSpotterNetworkLines() throws {
        let r = ReportParsers.parseSpotterNetwork(try Fixture.text("spotternetwork_dec.txt"))
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[0].category, .windGust)
        XCTAssertEqual(r[0].magnitude, 60)
        XCTAssertEqual(r[0].measured, true)
        XCTAssertEqual(r[1].magnitude, 0.75)
        XCTAssertNil(r[1].remark, "\"None\" isn't a remark")
        XCTAssertNil(r[2].magnitude)
    }

    func testSpotterNetworkGuesses() {
        XCTAssertEqual(ReportParsers.spotterNetworkCategory("Blizzard"), .snow)
        XCTAssertEqual(ReportParsers.spotterNetworkCategory("Freezing Rain"), .snow)
        XCTAssertEqual(ReportParsers.spotterNetworkCategory("Heavy Rain"), .heavyRain)
        func hail(_ notes: String) -> Double? {
            ReportParsers.parseSpotterNetwork("Icon: 47.0,-97.0,000,3,4,\"Reported By: Sam Spotter\\nHail\\nTime: 2026-12-23 00:39:17 UTC\\nNotes: \(notes)\"").first?.magnitude
        }
        XCTAssertNil(hail("2 miles west of town"))
        XCTAssertEqual(hail("2 miles west of town, 1.25 inch stones"), 1.25)
        XCTAssertEqual(hail(".75 inch"), 0.75)
    }

    func testMPingWinterTypes() throws {
        func one(_ cat: String, _ desc: String) throws -> StormReport? {
            let json = """
            {"results":[{"id":1,"obtime":"2026-12-23T01:00:00Z","category":"\(cat)","description":"\(desc)","geom":{"type":"Point","coordinates":[-97.0,47.9]}}]}
            """
            return try ReportParsers.parseMPing(Data(json.utf8)).first
        }
        XCTAssertEqual(try one("Rain/Snow", "Snow and/or Graupel")?.typeText, "snow and/or graupel")
        XCTAssertEqual(try one("Rain/Snow", "Freezing Rain")?.category, .snow)
        XCTAssertEqual(try one("Rain/Snow", "Rain")?.category, .heavyRain)
        XCTAssertEqual(try one("Reduced Visibility", "Blowing Snow")?.category, .snow)
        XCTAssertEqual(try one("Reduced Visibility", "Dense Fog")?.category, .other)
        XCTAssertEqual(try one("Winter Weather Impacts", "Roads impassable")?.category, .snow)
        XCTAssertNil(try one("Test", "Test"))
    }
}
