import XCTest
@testable import StormRadioCore

final class ScannerTests: XCTestCase {
    func testCountyTableLoads() {
        XCTAssertGreaterThan(CountyDirectory.all.count, 3200)
        let cleveland = CountyDirectory.county(fips: "40027")
        XCTAssertEqual(cleveland?.name, "Cleveland County")
        XCTAssertEqual(cleveland?.state, "OK")
        XCTAssertEqual(cleveland?.shortName, "Cleveland")
        XCTAssertEqual(cleveland?.displayName, "Cleveland County, OK")
        XCTAssertEqual(CountyDirectory.stateFIPS("ok"), "40")
        XCTAssertEqual(CountyDirectory.stateAbbreviation(fips: "6"), "CA")
        XCTAssertEqual(CountyDirectory.county(fips: "35013")?.name, "Doña Ana County")
    }

    func testNWSCodesToCounties() {
        XCTAssertEqual(CountyDirectory.county(ugc: "OKC027")?.name, "Cleveland County")
        XCTAssertNil(CountyDirectory.county(ugc: "OKZ027"), "forecast zones aren't counties")
        XCTAssertEqual(CountyDirectory.county(same: "040087")?.name, "McClain County")
        XCTAssertEqual(CountyDirectory.county(ugc: "LAC017")?.name, "Caddo Parish")
        XCTAssertEqual(CountyDirectory.county(ugc: "VAC760")?.displayName, "Richmond City, VA")

        var a = WeatherAlert(id: "x", event: "Tornado Warning")
        a.ugc = ["OKC027", "OKC087"]
        XCTAssertEqual(CountyDirectory.counties(for: a).map(\.shortName), ["Cleveland", "McClain"])
        // Zone-based alerts still name their counties through SAME codes.
        var w = WeatherAlert(id: "y", event: "Winter Storm Warning")
        w.ugc = ["OKZ024", "OKZ025"]
        w.sameCodes = ["040109", "040027", "040109"]
        XCTAssertEqual(CountyDirectory.counties(for: w).map(\.shortName), ["Oklahoma", "Cleveland"])
    }

    func testAlertParserKeepsSAMECodes() throws {
        let json = """
        {"features":[{"id":"a1","properties":{"id":"a1","event":"Tornado Warning","areaDesc":"Cleveland, OK",
        "geocode":{"SAME":["040027"],"UGC":["OKC027"]}}}]}
        """
        let alerts = try NWSAlertParser.parseCollection(Data(json.utf8))
        XCTAssertEqual(alerts.first?.sameCodes, ["040027"])
        XCTAssertEqual(alerts.first.map(CountyDirectory.counties(for:))?.first?.fips, "40027")
    }

    func testNearbyAndSearch() {
        let norman = GeoPoint(lat: 35.22, lon: -97.44)
        XCTAssertEqual(CountyDirectory.nearest(to: norman)?.fips, "40027")
        let near = CountyDirectory.within(miles: 40, of: norman).map { $0.county.shortName }
        XCTAssertEqual(near.first, "Cleveland")
        XCTAssertTrue(near.contains("McClain"))
        XCTAssertTrue(near.contains("Oklahoma"))
        XCTAssertFalse(near.contains("Tulsa"))

        XCTAssertEqual(CountyDirectory.search("cleveland ok").first?.fips, "40027")
        XCTAssertEqual(CountyDirectory.search("Cleveland County, OK").first?.fips, "40027")
        XCTAssertEqual(CountyDirectory.search("Saint Louis").prefix(2).map(\.state).sorted(), ["MN", "MO"])
        XCTAssertTrue(CountyDirectory.search("dona ana").contains { $0.fips == "35013" })
        XCTAssertEqual(CountyDirectory.search("st louis city").first?.fips, "29510")
    }

    func testMatchKeys() {
        XCTAssertEqual(CountyDirectory.matchKey("St. Louis city"), "stlouiscity")
        XCTAssertEqual(CountyDirectory.matchKey("Saint Louis City 3"), "stlouiscity")
        XCTAssertEqual(CountyDirectory.matchKey("Cleveland County"), CountyDirectory.matchKey("Cleveland4"))
        XCTAssertEqual(CountyDirectory.matchKey("Le Flore County"), CountyDirectory.matchKey("LeFlore"))
        XCTAssertEqual(CountyDirectory.matchKey("Juneau City and Borough"), "juneau")
        XCTAssertEqual(CountyDirectory.matchKey("Ste. Genevieve County"), CountyDirectory.matchKey("Sainte Genevieve"))
        XCTAssertNotEqual(CountyDirectory.matchKey("Baltimore County"), CountyDirectory.matchKey("Baltimore city"))
        XCTAssertEqual(CountyDirectory.matchKey("Doña Ana County"), "donaana")
    }

    func testBroadcastifyURLs() {
        XCTAssertEqual(Broadcastify.countyURL(ctid: 2141).absoluteString, "https://www.broadcastify.com/listen/ctid/2141")
        XCTAssertEqual(Broadcastify.countyURL(ctid: 2141, genre: .amateur).absoluteString, "https://www.broadcastify.com/listen/ctid/2141/amateur")
        XCTAssertEqual(Broadcastify.stateURL(stateFIPS: "06").absoluteString, "https://www.broadcastify.com/listen/stid/6")
        XCTAssertEqual(Broadcastify.stateFIPS(from: URL(string: "https://www.broadcastify.com/listen/stid/6/publicsafety")!), "06")
        XCTAssertEqual(Broadcastify.countyID(from: URL(string: "https://m.broadcastify.com/listen/ctid/2182")!), 2182)
        XCTAssertEqual(Broadcastify.feedID(from: URL(string: "https://www.broadcastify.com/listen/feed/318")!), 318)
        XCTAssertNil(Broadcastify.feedID(from: URL(string: "https://example.com/listen/feed/318")!))
        XCTAssertEqual(Broadcastify.cleanTitle("Oklahoma City Area Police and Fire Live Audio Feed"), "Oklahoma City Area Police and Fire")
    }

    /// The county list on Broadcastify's Oklahoma page (as read by the harvest script) and how counties resolve.
    func testDirectoryLookup() {
        let json = """
        [{"name":"Adair","id":2128,"count":5},{"name":"Canadian","id":2136,"count":2},{"name":"Cleveland","id":2141,"count":4},
         {"name":"McClain","id":2171,"count":null},{"name":"Oklahoma","id":2182,"count":11},{"name":"Woodward","id":2204,"count":1}]
        """
        let entries = Broadcastify.entries(fromJSON: json)
        XCTAssertEqual(entries.count, 6)
        var dir = ScannerDirectory()
        let now = Date()
        let cleveland = CountyDirectory.county(fips: "40027")!
        XCTAssertEqual(dir.lookup(cleveland, now: now), .unknown)
        XCTAssertEqual(dir.url(for: cleveland, now: now).absoluteString, "https://www.broadcastify.com/listen/stid/40")

        dir.record(stateFIPS: "40", entries: entries, now: now)
        XCTAssertEqual(dir.url(for: cleveland, now: now).absoluteString, "https://www.broadcastify.com/listen/ctid/2141")
        XCTAssertEqual(dir.url(for: cleveland, genre: .publicSafety, now: now).absoluteString, "https://www.broadcastify.com/listen/ctid/2141/publicsafety")
        XCTAssertEqual(dir.feedSummary(cleveland, now: now), "4 feeds")
        XCTAssertEqual(dir.feedSummary(CountyDirectory.county(fips: "40087")!, now: now), "On Broadcastify")
        XCTAssertEqual(dir.feedSummary(CountyDirectory.county(fips: "40153")!, now: now), "1 feed")

        // Grady County isn't on the list: no feeds there, so suggest neighbors that have some.
        let grady = CountyDirectory.county(fips: "40051")!
        XCTAssertEqual(dir.lookup(grady, now: now), .noFeeds)
        XCTAssertEqual(dir.feedSummary(grady, now: now), "No feeds listed")
        let suggestions = dir.countiesWithFeeds(near: grady, now: now).map(\.shortName)
        XCTAssertTrue(suggestions.contains("Cleveland"))
        XCTAssertTrue(suggestions.contains("McClain"))

        // Stale lists are read again.
        let later = now.addingTimeInterval(ScannerDirectory.maxAge + 60)
        XCTAssertEqual(dir.lookup(grady, now: later), .unknown)
        XCTAssertEqual(dir.url(for: cleveland, now: later).absoluteString, "https://www.broadcastify.com/listen/ctid/2141")
    }

    func testPremiumAndFeedLinks() {
        XCTAssertEqual(Broadcastify.premiumStreamURL(feedID: 318).absoluteString, "https://audio.broadcastify.com/318.mp3")
        XCTAssertEqual(Broadcastify.basicAuthHeader(username: "user", password: "pass"), "Basic dXNlcjpwYXNz")
        let links = Broadcastify.feedLinks(fromJSON: #"[{"id":318,"name":"Oklahoma City Area Police and Fire"},{"id":318,"name":"dup"},{"id":7632,"name":" Edmond Police and Fire "},{"id":0,"name":"x"}]"#)
        XCTAssertEqual(links.map(\.id), [318, 7632])
        XCTAssertEqual(links[1].name, "Edmond Police and Fire")
        XCTAssertTrue(Broadcastify.feedHarvestScript.contains(#"/\/listen\/feed\/(\d+)/"#))
    }

    func testFeedsAndPlaylists() {
        XCTAssertTrue(ScannerFeed(name: "a", url: "https://audio.broadcastify.com/318.mp3").isDirectStream)
        XCTAssertTrue(ScannerFeed(name: "b", url: "https://example.com/live.m3u8").isDirectStream)
        XCTAssertFalse(ScannerFeed(name: "c", url: "https://www.broadcastify.com/listen/feed/318").isDirectStream)
        let pls = "[playlist]\nNumberOfEntries=1\nFile1=https://stream.example.com:8000/scanner\nTitle1=Scanner\n"
        XCTAssertEqual(StreamPlaylist.firstURL(in: pls)?.absoluteString, "https://stream.example.com:8000/scanner")
        XCTAssertEqual(StreamPlaylist.firstURL(in: "#EXTM3U\n#EXTINF:-1,Feed\nhttp://x.example/a.mp3\n")?.absoluteString, "http://x.example/a.mp3")
        XCTAssertNil(StreamPlaylist.firstURL(in: "nothing here"))
    }
}
