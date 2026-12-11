import XCTest
@testable import StormRadioCore

final class RadioTests: XCTestCase {
    func testBundledCoverage() throws {
        let c = NWRCoverage.bundled
        XCTAssertGreaterThan(c.transmitters.count, 1000)
        XCTAssertGreaterThan(c.counties.count, 3000)
        let norman = GeoPoint(lat: 35.22, lon: -97.44)
        // Cleveland County, OK is covered by Oklahoma City (162.400, 1080 W) and Chickasha (162.450, 345 W). Chickasha is a bit
        // closer to Norman, but Oklahoma City's much stronger signal makes it the better pick.
        let here = c.stations(forCounty: "40027", near: norman)
        XCTAssertEqual(here.map(\.transmitter.callSign), ["WXK85", "KJY94"])
        XCTAssertEqual(here.first?.transmitter.frequency, "162.400")
        XCTAssertEqual(here.first?.transmitter.weatherChannel, "WX2")
        XCTAssertEqual(here.first?.transmitter.office, "Norman, OK")
        XCTAssertEqual(c.best(forCounty: "40027", near: norman)?.site, "Oklahoma City")
        XCTAssertEqual(c.nearby(norman, miles: 40).first?.transmitter.callSign, "KJY94", "nearby is sorted by distance")
    }

    func testParseCCL() {
        let js = """
        var ST = [];
        ST[0] = "OK";
        COUNTY[0] = "Cleveland";
        SAME[0] = "040027";
        SITENAME[0] = "Oklahoma City";
        SITELOC[0] = "Oklahoma City";
        SITESTATE[0] = "OK";
        FREQ[0] = "162.400";
        CALLSIGN[0] = "WXK85";
        LAT[0] = "35.5681";
        LON[0] = "-97.489111";
        PWR[0] = "1080";
        STATUS[0] = "NORMAL";
        WFO[0] = "Norman|OK";
        REMARKS[0] = "";

        SAME[1] = "040087";
        SITENAME[1] = "Ada";
        SITELOC[1] = "Ada";
        SITESTATE[1] = "OK";
        FREQ[1] = "162.425";
        CALLSIGN[1] = "WXK86";
        LAT[1] = "34.77";
        LON[1] = "-96.67";
        PWR[1] = "300";
        STATUS[1] = "OUT OF SERVICE";
        WFO[1] = "Norman|OK";
        REMARKS[1] = "E";
        """
        let c = NWRCoverage.parseCCL(js)
        XCTAssertEqual(c.transmitters.count, 2)
        XCTAssertEqual(c.stations(forCounty: "40027").first?.transmitter.watts, 1080)
        XCTAssertEqual(c.stations(forCounty: "40087").first?.part, "E")
        XCTAssertTrue(c.stations(forCounty: "40087").first?.transmitter.isOutOfService ?? false)
        XCTAssertEqual(NWRCoverage.partText("E"), "covers the east part")
        XCTAssertNil(NWRCoverage.partText("ALL"))
        XCTAssertNotNil(c.updated)
    }

    func testChannelsAndLinks() {
        XCTAssertEqual(RadioChannels.noaa.count, 7)
        XCTAssertEqual(RadioChannels.frsGMRS.count, 22)
        XCTAssertEqual(RadioChannels.frsGMRS[18].frequency, "462.6500")
        XCTAssertEqual(RadioChannels.frsGMRS[18].name, "FRS/GMRS 19")
        XCTAssertEqual(RadioChannels.murs.map(\.frequency), ["151.820", "151.880", "151.940", "154.570", "154.600"])
        let url = RadioChannels.repeaterBookURL(near: GeoPoint(lat: 35.22, lon: -97.44)).absoluteString
        XCTAssertTrue(url.hasPrefix("https://www.repeaterbook.com/repeaters/prox2_result.php?lat=35.2200&long=-97.4400&distance=30&Dunit=m"), url)
        XCTAssertEqual(RadioChannels.radioReferenceCounty(ctid: 2141).absoluteString, "https://www.radioreference.com/db/browse/ctid/2141")
        XCTAssertEqual(RadioChannels.radioReferenceState(stateFIPS: "06").absoluteString, "https://www.radioreference.com/db/browse/stid/6")
    }

    func testCountyChangeAnnouncement() {
        let mcclain = CountyDirectory.county(fips: "40087")!
        let a = RadioAnnouncer.countyChange(mcclain, coverage: .bundled, point: GeoPoint(lat: 35.0, lon: -97.4), mode: .speak, now: Date())
        XCTAssertTrue(a.spokenText.hasPrefix("Now in McClain County. NOAA Weather Radio 162."), a.spokenText)
        XCTAssertEqual(a.category, .location)
    }
}
