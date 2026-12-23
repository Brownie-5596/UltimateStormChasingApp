import XCTest
import ChaseKit
import StormRadioCore
@testable import LocalCore

final class UrgencyTests: XCTestCase {
    let ranker = UrgencyRanker()

    func testCriticalKeywords() {
        XCTAssertEqual(ranker.rank(text: "Two people trapped after a rollover on Hwy 2").level, .critical)
        XCTAssertEqual(ranker.rank(text: "Downed power lines across County Road 5").level, .critical)
        XCTAssertEqual(ranker.rank(text: "Tornado reported on the ground near Larimore").level, .critical)
        XCTAssertEqual(ranker.rank(text: "Barn collapsed, owner injured").level, .critical)
    }

    func testNotableAndNormalAndLow() {
        XCTAssertEqual(ranker.rank(text: "Several trees down in town").level, .notable)
        XCTAssertEqual(ranker.rank(text: "Quarter size hail falling now").level, .notable)
        XCTAssertEqual(ranker.rank(text: "Street flooding on 42nd").level, .notable)
        XCTAssertEqual(ranker.rank(text: "Clouds building to the west").level, .normal)
        XCTAssertEqual(ranker.rank(text: "This is a test of the siren system").level, .low)
        // A low word never lowers something urgent.
        XCTAssertEqual(ranker.rank(text: "Not a drill: people trapped").level, .critical)
    }

    func testMatchedKeywordsAreReported() {
        let r = ranker.rank(text: "Rollover, driver trapped")
        XCTAssertTrue(r.matched.contains("trapped"))
        XCTAssertTrue(r.matched.contains("rollover"))
    }

    func testEditableLists() {
        var k = UrgencyKeywords.defaults
        k.critical.append("cattle on the road")
        let custom = UrgencyRanker(keywords: k)
        XCTAssertEqual(custom.rank(text: "Cattle out on the road at mile 12").level, .critical)
    }

    func testReportTypeRanks() {
        let tor = LocalReport(id: "1", source: "NWS", sourceKind: .nwsLSR, postedAt: Date(), text: "Tornado", lsrType: "TORNADO")
        XCTAssertEqual(ranker.rank(tor).level, .critical)
        let hail = LocalReport(id: "2", source: "NWS", sourceKind: .nwsLSR, postedAt: Date(), text: "Spotter report",
                               lsrType: "HAIL", magnitude: 1.0)
        XCTAssertEqual(ranker.rank(hail).level, .notable)
        var big = hail
        big.magnitude = 2.75
        XCTAssertEqual(ranker.rank(big).level, .critical)
        let gust = LocalReport(id: "3", source: "NWS", sourceKind: .nwsLSR, postedAt: Date(), text: "Gust", lsrType: "windGust",
                               magnitude: 60)
        XCTAssertEqual(ranker.rank(gust).level, .normal)
    }

    func testStemming() {
        XCTAssertEqual(LocalText.stem("downed"), "down")
        XCTAssertEqual(LocalText.stem("lines"), "line")
        XCTAssertEqual(LocalText.stem("flooding"), "flood")
        XCTAssertEqual(LocalText.stem("trapped"), "trap")
        XCTAssertEqual(LocalText.stem("injuries"), "injury")
        XCTAssertEqual(LocalText.stem("collapsed"), LocalText.stem("collapse"))
        XCTAssertEqual(LocalText.stem("rolled"), "roll")
    }

    func testSpeakableText() {
        let s = LocalText.speakable("🚨 Rollover on I-29 @omaha_scanner #newx https://t.co/abc")
        XCTAssertFalse(s.contains("http"))
        XCTAssertFalse(s.contains("@"))
        XCTAssertFalse(s.contains("#"))
        XCTAssertFalse(s.contains("🚨"))
        XCTAssertTrue(s.contains("Rollover on I-29"))
    }
}

final class MergeTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    func report(_ id: String, _ text: String, minutes: Double, lat: Double? = 47.90, lon: Double? = -97.60,
                fips: String? = "38035", kind: LocalSourceKind = .x, source: String? = nil, lsr: String? = nil) -> LocalReport {
        LocalReport(id: id, source: source ?? "Source \(id)", sourceKind: kind, postedAt: t0.addingTimeInterval(minutes * 60), text: text,
                    place: LocalPlace(countyFIPS: fips, lat: lat, lon: lon, precision: .town), lsrType: lsr)
    }

    func testMergesSameEventFromSeveralSources() {
        let a = report("a", "Tornado on the ground near Larimore", minutes: 0)
        let b = report("b", "TORNADO on the ground just west of Larimore!!", minutes: 5, lat: 47.91, lon: -97.65)
        let c = report("c", "Tornado", minutes: 8, kind: .nwsLSR, source: "NWS Grand Forks", lsr: "TORNADO")
        let clusters = LocalMerger().merge([a, b, c])
        XCTAssertEqual(clusters.count, 1)
        XCTAssertEqual(clusters[0].reports.count, 3)
        XCTAssertEqual(clusters[0].urgency.level, .critical)
        // An official source is shown first.
        XCTAssertEqual(clusters[0].primary.id, "c")
        XCTAssertEqual(clusters[0].sources, ["Source a", "Source b", "NWS Grand Forks"])
    }

    func testDoesNotMergeFarApartOrLateOrDifferent() {
        let a = report("a", "Trees down on Main Street", minutes: 0)
        let farAway = report("b", "Trees down on Main Street", minutes: 2, lat: 46.9, lon: -96.8, fips: "38017")
        let late = report("c", "Trees down on Main Street", minutes: 90)
        let different = report("d", "Hail the size of quarters", minutes: 3)
        XCTAssertEqual(LocalMerger().merge([a, farAway, late, different]).count, 4)
    }

    func testSameLinkAlwaysMerges() {
        var a = report("a", "Post one", minutes: 0)
        var b = report("b", "Totally different words", minutes: 200)
        a.url = "https://x.com/s/1"
        b.url = "https://x.com/s/1"
        XCTAssertEqual(LocalMerger().merge([a, b]).count, 1)
    }

    func testDuplicateIDsCollapse() {
        let a = report("a", "Hail", minutes: 0)
        XCTAssertEqual(LocalMerger().merge([a, a]).first?.reports.count, 1)
    }

    func testUnplacedReportsNeedNearlySameWords() {
        let a = report("a", "Semi rolled over on I-29 near mile marker 138", minutes: 0, lat: nil, lon: nil, fips: nil)
        let b = report("b", "Semi rolled over on I-29 near mile marker 138, driver trapped", minutes: 4, lat: nil, lon: nil, fips: nil)
        let c = report("c", "Semi stuck in a ditch", minutes: 4, lat: nil, lon: nil, fips: nil)
        let out = LocalMerger().merge([a, b, c])
        XCTAssertEqual(out.count, 2)
    }

    func testFeedOrderUrgentFirstThenNewest() {
        let now = t0.addingTimeInterval(3600)
        let urgent = LocalCluster(id: "u", reports: [report("u", "x", minutes: 10)], urgency: UrgencyResult(level: .critical, matched: []))
        let newer = LocalCluster(id: "n", reports: [report("n", "y", minutes: 50)], urgency: UrgencyResult(level: .notable, matched: []))
        let oldUrgent = LocalCluster(id: "o", reports: [report("o", "z", minutes: -200)], urgency: UrgencyResult(level: .critical, matched: []))
        let sorted = LocalRanking.sorted([oldUrgent, newer, urgent], now: now)
        XCTAssertEqual(sorted.map(\.id), ["u", "n", "o"])
        XCTAssertEqual(LocalRanking.sorted([oldUrgent, newer, urgent], now: now, newestFirst: true).map(\.id), ["n", "u", "o"])
    }
}

final class FilterTests: XCTestCase {
    let gf = GeoPoint(lat: 47.925, lon: -97.03)

    func r(_ id: String, _ text: String, source: String = "A", lat: Double? = nil, lon: Double? = nil, fips: String? = nil,
           minutesAgo: Double = 1) -> LocalReport {
        LocalReport(id: id, source: source, sourceKind: .x, postedAt: Date().addingTimeInterval(-minutesAgo * 60), text: text,
                    place: lat == nil && fips == nil ? nil : LocalPlace(countyFIPS: fips, lat: lat, lon: lon))
    }

    func testMutes() {
        let f = LocalFilter(mutes: LocalMuteRules(sources: ["Spammy Page"], keywords: ["giveaway"], counties: ["38017"]))
        let ctx = LocalFilterContext(you: gf)
        XCTAssertFalse(f.allows(r("1", "hello", source: "spammy page"), context: ctx))
        XCTAssertFalse(f.allows(r("2", "Big GIVEAWAYS today"), context: ctx))
        XCTAssertFalse(f.allows(r("3", "Trees down", fips: "38017"), context: ctx))
        XCTAssertTrue(f.allows(r("4", "Trees down", fips: "38035"), context: ctx))
    }

    func testWithinMiles() {
        let f = LocalFilter(scope: .withinMiles, radiusMiles: 50)
        let ctx = LocalFilterContext(you: gf)
        XCTAssertTrue(f.allows(r("1", "x", lat: 47.9, lon: -97.6), context: ctx))
        XCTAssertFalse(f.allows(r("2", "x", lat: 41.26, lon: -96.05), context: ctx))
        XCTAssertTrue(f.allows(r("3", "no place"), context: ctx))
        XCTAssertFalse(LocalFilter(scope: .withinMiles, hideUnplaced: true).allows(r("3", "no place"), context: ctx))
    }

    func testNearYouAndUnderWarnings() {
        let ctx = LocalFilterContext(you: gf, yourCountyFIPS: "38035", warnedCountyFIPS: ["38097"])
        let near = LocalFilter(scope: .nearYou)
        XCTAssertTrue(near.allows(r("1", "x", fips: "38035"), context: ctx))
        XCTAssertFalse(near.allows(r("2", "x", fips: "38105"), context: ctx)) // Williams County, far west
        let warned = LocalFilter(scope: .underWarnings)
        XCTAssertTrue(warned.allows(r("3", "x", fips: "38097"), context: ctx))
        XCTAssertTrue(warned.allows(r("4", "x", fips: "38035"), context: ctx))
        XCTAssertFalse(warned.allows(r("5", "x", fips: "38017"), context: ctx))
    }

    func testMaxAgeAndHiddenIDs() {
        let f = LocalFilter(mutes: LocalMuteRules(reportIDs: ["h"]), maxAgeHours: 2)
        let ctx = LocalFilterContext()
        XCTAssertFalse(f.allows(r("old", "x", minutesAgo: 200), context: ctx))
        XCTAssertFalse(f.allows(r("h", "x"), context: ctx))
        XCTAssertTrue(f.allows(r("ok", "x"), context: ctx))
    }

    func testMuteToggle() {
        var m = LocalMuteRules()
        m.toggleSource("Omaha Scanner")
        XCTAssertEqual(m.sources, ["Omaha Scanner"])
        m.toggleSource("omaha scanner")
        XCTAssertTrue(m.sources.isEmpty)
    }
}

final class PlaceTests: XCTestCase {
    let gaz = LocalGazetteer.shared
    let gf = GeoPoint(lat: 47.925, lon: -97.03)

    func testGazetteerLoads() {
        XCTAssertGreaterThan(gaz.towns.count, 5000)
        XCTAssertEqual(gaz.find("Larimore", state: "ND").count, 1)
    }

    func testRelativeLocation() {
        let larimore = gaz.find("Larimore", state: "ND")[0].point
        let p = Geo.destination(from: larimore, bearingDegrees: 225, miles: 3)
        let rel = gaz.nearest(to: p)!
        XCTAssertEqual(rel.town.name, "Larimore")
        XCTAssertEqual(rel.short, "3 mi SW of Larimore")
        XCTAssertEqual(rel.spoken, "3 miles southwest of Larimore")
        XCTAssertEqual(gaz.nearest(to: larimore)!.short, "Larimore")
    }

    func testGeocodeRelativeText() {
        let g = LocalGeocoder()
        let p = g.locate("Funnel cloud 3 mi SW of Larimore moving east", near: gf)
        XCTAssertEqual(p?.precision, .exact)
        XCTAssertEqual(p?.countyFIPS, "38035")
        XCTAssertEqual(p?.name, "3 mi SW of Larimore")
        let lsrStyle = g.locate("2 ENE Larimore", near: gf)
        XCTAssertEqual(lsrStyle?.precision, .exact)
    }

    func testGeocodeTownStateCountyAndBareTown() {
        let g = LocalGeocoder()
        XCTAssertEqual(g.locate("Hail in Blair, NE right now", near: nil)?.state, "NE")
        let county = g.locate("Trees down across Grand Forks County", near: gf)
        XCTAssertEqual(county?.countyFIPS, "38035")
        XCTAssertEqual(county?.precision, .county)
        let bare = g.locate("Power out in Larimore and Emerado", near: gf)
        XCTAssertEqual(bare?.precision, .town)
        XCTAssertNil(g.locate("Storm update: stay safe everyone", near: gf))
    }
}

final class WhoToCallTests: XCTestCase {
    func testGrandForksCounty() {
        let card = WhoToCall.card(countyFIPS: "38035", at: GeoPoint(lat: 47.925, lon: -97.03))
        XCTAssertEqual(card.state, "ND")
        XCTAssertEqual(card.entries(.nwsOffice).first?.phone, "701-772-0720")
        XCTAssertEqual(card.entries(.sheriff).first?.phone, "701-780-8280")
        XCTAssertTrue(card.entries(.utility).contains { $0.name == "Otter Tail Power" && $0.phone != nil })
        XCTAssertEqual(card.entries(.roads).first?.phone, "511")
        XCTAssertEqual(card.entries(.hospital).first?.name, "Altru Hospital")
    }

    func testDouglasCountyNE() {
        let card = WhoToCall.card(countyFIPS: "31055", at: GeoPoint(lat: 41.26, lon: -96.05))
        XCTAssertEqual(card.entries(.nwsOffice).first?.phone, "402-359-5166")
        XCTAssertEqual(card.entries(.sheriff).first?.phone, "402-444-5802")
        XCTAssertEqual(card.entries(.utility).first?.name, "OPPD")
        XCTAssertEqual(card.entries(.patrol).first?.phone, "*55")
        XCTAssertNil(card.entries(.patrol).first?.dialURL)
        XCTAssertEqual(card.entries(.hospital).count, 2)
    }

    func testEveryNDAndNECountyHasNWSAndSheriffData() {
        for st in ["ND", "NE"] {
            let s = WhoToCallDirectory.shared.state(st)!
            for (fips, c) in s.counties {
                XCTAssertFalse(c.offices.isEmpty, "\(fips) has no NWS office")
                for o in c.offices { XCTAssertNotNil(NWSOfficePhones.main[o], "no number for \(o)") }
            }
        }
        XCTAssertTrue(WhoToCallDirectory.shared.state("ND")!.counties.values.allSatisfy { $0.sheriff?.phone != nil })
    }

    func testOverrides() {
        var o = WhoToCallOverrides()
        o.spotterLines["FGF"] = "701-555-0100"
        o.sheriffs["38035"] = "701-555-0101"
        o.starredUtility["38035"] = "Nodak Electric Coop Inc"
        o.utilityPhones["Nodak Electric Coop Inc"] = "701-555-0102"
        o.custom = [WhoToCallCustom(name: "Chase partner", phone: "701-555-0103")]
        let card = WhoToCall.card(countyFIPS: "38035", at: nil, overrides: o)
        XCTAssertEqual(card.entries(.nwsSpotter).first?.phone, "701-555-0100")
        XCTAssertEqual(card.entries(.sheriff).first?.phone, "701-555-0101")
        XCTAssertEqual(card.entries(.utility).first?.name, "Nodak Electric Coop Inc")
        XCTAssertEqual(card.entries(.utility).first?.phone, "701-555-0102")
        XCTAssertEqual(card.entries(.custom).first?.name, "Chase partner")
    }

    func testDialAndSpoken() {
        XCTAssertEqual(WhoToCall.dialURL("701-772-0720")?.absoluteString, "tel:7017720720")
        XCTAssertEqual(WhoToCall.dialURL("511")?.absoluteString, "tel:511")
        XCTAssertNil(WhoToCall.dialURL("*55"))
        XCTAssertEqual(WhoToCall.spokenNumber("701-772-0720"), "7 0 1, 7 7 2, 0 7 2 0")
    }

    func testStateWithoutBundleSaysSo() {
        let card = WhoToCall.card(countyFIPS: "56021", at: nil) // Laramie County, WY
        XCTAssertTrue(card.notes.contains { $0.contains("WY") })
        XCTAssertFalse(card.entries(.nwsOffice).isEmpty)
    }
}

final class FormatterTests: XCTestCase {
    var formatter: ReportFormatter {
        ReportFormatter(reporter: ReporterInfo(name: "Test Spotter", spotterID: "FGF12", hashtags: ["ndwx"]),
                        timeZone: TimeZone(identifier: "America/Chicago")!)
    }
    let larimore = LocalGazetteer.shared.find("Larimore", state: "ND")[0].point
    let time = ISO8601DateFormatter().date(from: "2026-06-14T23:42:00Z")!

    func testTornadoAllThreeOutputs() {
        let observer = Geo.destination(from: larimore, bearingDegrees: 45, miles: 5)
        // Tornado 5 miles to my southwest = about at Larimore... then 3 more miles SW.
        let o = Observation(kind: .tornado, time: time, observer: observer, distanceMiles: 8, directionFromYou: 225,
                            movingToward: 45, details: "Debris in the air")
        let out = formatter.format(o)
        XCTAssertEqual(out.locationLine, "3 mi SW of Larimore, Grand Forks County, ND")
        XCTAssertTrue(out.phoneScript.contains("N W S"))
        XCTAssertTrue(out.phoneScript.contains("6:42 PM Central"))
        XCTAssertTrue(out.phoneScript.contains("3 miles southwest of Larimore, in Grand Forks County, North Dakota"))
        XCTAssertTrue(out.phoneScript.contains("spotter I D F G F 1 2"))
        XCTAssertFalse(out.phoneScript.contains("http"))
        XCTAssertTrue(out.xPost.hasPrefix("TORNADO 3 mi SW of Larimore"))
        XCTAssertTrue(out.xPost.contains("6:42 PM CDT"))
        XCTAssertTrue(out.xPost.hasSuffix("#ndwx"))
        XCTAssertLessThanOrEqual(out.xPost.count, 280)
        XCTAssertTrue(out.spotterNetworkText.contains("Type: Tornado"))
        XCTAssertEqual(out.mping?.descriptionID, 38)
    }

    func testHailSizesAndMPing() {
        let o = Observation(kind: .hail, time: time, observer: larimore, hailInches: 1.0)
        let out = formatter.format(o)
        XCTAssertTrue(out.phoneScript.contains("1 inch, quarter size hail"), out.phoneScript)
        XCTAssertTrue(out.xPost.hasPrefix("Quarter size hail (1.00 in) Larimore"))
        XCTAssertEqual(out.mping?.descriptionID, 16)
        XCTAssertEqual(formatter.mping(Observation(kind: .hail, observer: larimore, hailInches: 1.75))?.descriptionID, 19)
        XCTAssertEqual(formatter.mping(Observation(kind: .hail, observer: larimore, hailInches: 6))?.descriptionID, 32)
        let body = String(data: try! out.mping!.body(), encoding: .utf8)!
        XCTAssertTrue(body.contains("\"description_id\":16"))
        XCTAssertTrue(body.contains("\"coordinates\":["))
    }

    func testWinterAndNoMPingForFunnel() {
        let o = Observation(kind: .blizzard, time: time, observer: larimore, visibilityMiles: 0.25, details: "Cars stranded on US 2")
        let out = formatter.format(o)
        XCTAssertTrue(out.phoneScript.contains("visibility of 0.2"), out.phoneScript)
        XCTAssertEqual(out.mping?.descriptionID, 47)
        XCTAssertNil(formatter.mping(Observation(kind: .funnelCloud, observer: larimore)))
        XCTAssertNil(formatter.mping(Observation(kind: .tornado)))
    }

    func testLongPostIsTrimmedKeepingHashtags() {
        let o = Observation(kind: .windDamage, time: time, observer: larimore, windMph: 70,
                            details: String(repeating: "Large trees snapped and a machine shed destroyed. ", count: 10))
        let out = formatter.format(o)
        XCTAssertLessThanOrEqual(out.xPost.count, 280)
        XCTAssertTrue(out.xPost.hasSuffix("#ndwx"))
    }
}

final class SourceTests: XCTestCase {
    func testBlueskyAuthorFeed() throws {
        let json = """
        {"feed":[{"post":{"uri":"at://did:plc:abc/app.bsky.feed.post/3kxyz","cid":"c",
          "author":{"did":"did:plc:abc","handle":"example.bsky.social","displayName":"Example Scanner"},
          "record":{"$type":"app.bsky.feed.post","createdAt":"2026-06-14T23:40:00.000Z","text":"Tree down blocking the road in Larimore"},
          "embed":{"$type":"app.bsky.embed.images#view","images":[]},"indexedAt":"2026-06-14T23:40:01.000Z"}}]}
        """
        let out = try LocalSources.parseBluesky(Data(json.utf8), geocoder: LocalGeocoder(), near: GeoPoint(lat: 47.92, lon: -97.03))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out[0].source, "Example Scanner")
        XCTAssertEqual(out[0].url, "https://bsky.app/profile/example.bsky.social/post/3kxyz")
        XCTAssertTrue(out[0].hasPhoto)
        XCTAssertEqual(out[0].place?.name, "Larimore")
        XCTAssertNotNil(LocalSources.blueskyAuthorFeedURL(handle: "example.bsky.social"))
        XCTAssertEqual(LocalSources.blueskySearchURL(query: "tornado", since: nil)?.host, "api.bsky.app")
    }

    func testRSSAndIEMBot() {
        let xml = """
        <?xml version='1.0' encoding='UTF-8'?><rss version="2.0"><channel><title>fgfchat</title>
        <item><title>FGF issues Hazardous Weather Outlook (HWO) at Dec 11, 11:47 AM CST</title>
          <link>https://mesonet.agron.iastate.edu/p.php?pid=1</link><description><![CDATA[<pre>Outlook text</pre>]]></description>
          <pubDate>Fri, 11 Dec 2026 17:47:00 +0000</pubDate><guid>g1</guid></item>
        <item><title>FGF issues Local Storm Report (LSR) at Jun 14, 6:45 PM CDT ... TORNADO 3 SW Larimore</title>
          <link>https://mesonet.agron.iastate.edu/p.php?pid=2</link><description><![CDATA[<pre>TORNADO REPORTED BY TRAINED SPOTTER &amp; CONFIRMED</pre>]]></description>
          <pubDate>Sun, 14 Jun 2026 23:45:00 +0000</pubDate><guid>g2</guid></item>
        </channel></rss>
        """
        let items = LocalSources.parseRSS(Data(xml.utf8))
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[1].guid, "g2")
        XCTAssertNotNil(items[1].pubDate)
        let all = LocalSources.reports(fromRSS: items, sourceName: "NWS Grand Forks", kind: .nwsText)
        XCTAssertEqual(all.count, 2)
        let iembot = LocalSources.reports(fromRSS: items, sourceName: "NWS Grand Forks", kind: .nwsText, iembot: true,
                                          geocoder: LocalGeocoder(), near: GeoPoint(lat: 47.92, lon: -97.03))
        XCTAssertEqual(iembot.count, 1)
        XCTAssertTrue(iembot[0].text.contains("TRAINED SPOTTER & CONFIRMED"))
        XCTAssertEqual(iembot[0].place?.countyFIPS, "38035")
        XCTAssertEqual(LocalSources.iembotURL(office: "KFGF")?.absoluteString, "https://weather.im/iembot-rss/wfo/fgfchat.xml")
    }

    /// Every NWS storm report links to the same general page; that must not make them one item (live data, Dec 2026).
    func testStormReportsWithTheSameLinkStaySeparate() {
        let t = Date()
        func lsr(_ id: String, _ cat: ReportCategory, _ type: String, _ mag: Double?, _ unit: String?, _ lat: Double, _ lon: Double) -> LocalReport {
            LocalReport(StormReport(id: id, source: .nwsLSR, category: cat, typeText: type, magnitude: mag, unit: unit,
                                    point: GeoPoint(lat: lat, lon: lon), eventTime: t, office: "FGF"))
        }
        let list = [lsr("a", .snow, "blizzard", nil, nil, 48.0, -98.0), lsr("b", .snow, "snow", 0.3, "inch", 46.9, -96.8),
                    lsr("c", .windGust, "non-thunderstorm wind gust", 61, "mph", 47.5, -99.0)]
        XCTAssertEqual(list[0].url, list[1].url)
        XCTAssertEqual(LocalMerger().merge(list).count, 3)
        XCTAssertEqual(list[1].text, "Snow 0.3 in")
        XCTAssertEqual(list[2].text, "Non-thunderstorm wind gust 61 mph")
    }

    func testStormReportConversion() {
        let sr = StormReport(id: "x", source: .nwsLSR, category: .hail, typeText: "hail", magnitude: 1.75, unit: "INCH",
                             reporter: "TRAINED SPOTTER", place: "3 SW LARIMORE", county: "GRAND FORKS", state: "ND",
                             remark: "Covering the ground.", point: GeoPoint(lat: 47.87, lon: -97.67), eventTime: Date(), office: "FGF")
        let r = LocalReport(sr)
        XCTAssertEqual(r.sourceKind, .nwsLSR)
        XCTAssertEqual(r.source, "NWS Grand Forks")
        XCTAssertEqual(r.place?.countyFIPS, "38035")
        XCTAssertEqual(r.category, .hail)
        XCTAssertTrue(r.text.contains("1.75 in"))
        XCTAssertEqual(UrgencyRanker().rank(r).level, .notable)
    }
}

final class FeedFormatTests: XCTestCase {
    func testEngineEnvelopeDecodesLeniently() throws {
        let json = """
        {"format":"ultimate-chase-feed","version":1,"feed":"local-reports","generated":"2026-06-14T23:50:00Z","items":[
          {"id":"x|1","source":"Omaha Scanner","sourceKind":"x","postedAt":"2026-06-14T23:41:12Z","fetchedAt":"2026-06-14T23:42:00Z",
           "text":"Trees down on Blondo","url":"https://x.com/omaha_scanner/status/1","hasPhoto":true,
           "place":{"name":"Omaha","countyFIPS":"31055","state":"NE","lat":41.27,"lon":-96.1,"precision":"town"},
           "urgency":2,"keywordsMatched":["trees down"],"clusterId":"c1","someNewField":42},
          {"id":"tg|2","text":"Minimal item","sourceKind":"telegram","place":{"precision":"street"}}
        ]}
        """
        let feed = try RemoteFeedClient.decode(Data(json.utf8), as: LocalReport.self)
        XCTAssertEqual(feed.items.count, 2)
        XCTAssertEqual(feed.items[0].place?.countyFIPS, "31055")
        XCTAssertEqual(feed.items[0].urgency, 2)
        XCTAssertEqual(feed.items[1].sourceKind, .other)
        XCTAssertEqual(feed.items[1].place?.precision, .unknown)
        XCTAssertEqual(feed.items[1].source, "Unknown source")
    }

    func testSamplesRoundTrip() throws {
        let data = try JSONEncoder.chaseKit.encode(LocalSamples.feed())
        let back = try RemoteFeedClient.decode(data, as: LocalReport.self)
        XCTAssertEqual(back.items.count, 5)
        let clusters = LocalMerger().merge(back.items)
        // The two I-29 rollover posts merge.
        XCTAssertEqual(clusters.count, 4)
        XCTAssertEqual(clusters[0].urgency.level, .critical)
        XCTAssertEqual(clusters[0].reports.count, 2)
    }
}

final class ReplayAndHistoryTests: XCTestCase {
    func testHistoryAppendDedupesAndReads() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("localhist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let h = LocalHistory(directory: dir)
        let items = LocalSamples.feed().items
        XCTAssertEqual(h.append(items), 5)
        XCTAssertEqual(h.append(items), 0)
        let h2 = LocalHistory(directory: dir)
        XCTAssertEqual(h2.append(items), 0)
        let back = h2.reports(from: Date().addingTimeInterval(-3600), to: Date())
        XCTAssertEqual(back.count, 5)
        XCTAssertEqual(back.first?.id, "sample-5") // oldest first
        XCTAssertFalse(h2.days().isEmpty)
        XCTAssertGreaterThan(h2.sizeBytes(), 0)
    }

    func testReplayVisibility() {
        let now = Date()
        let items = LocalSamples.feed(now: now).items
        let replay = LocalReplay(reports: items, start: now.addingTimeInterval(-3600), end: now)
        XCTAssertEqual(replay.visible(at: now.addingTimeInterval(-30 * 60)).count, 1)
        XCTAssertEqual(replay.visible(at: now).count, 4)
        XCTAssertEqual(replay.visible(at: now, trailMinutes: 10).count, 1)
        XCTAssertEqual(replay.visible(at: now, trailMinutes: 15).count, 2)
        XCTAssertEqual(replay.histogram(buckets: 6).reduce(0) { $0 + $1.count }, 4)
        XCTAssertEqual(replay.time(at: 0.5).timeIntervalSince(now), -1800, accuracy: 1)
    }
}

final class SettingsAndSpeechTests: XCTestCase {
    func testSettingsMergeOntoDefaults() throws {
        var chase = ChaseSettings.defaults
        chase.modules["local"] = .object(["radiusMiles": .number(50), "speech": .object(["enabled": .bool(true)])])
        let s = chase.module(LocalSettings.self)
        XCTAssertEqual(s.radiusMiles, 50)
        XCTAssertTrue(s.speech.enabled)
        XCTAssertEqual(s.speech.priority, 6)
        XCTAssertEqual(s.keywords, .defaults)
        var edited = s
        edited.mutes.toggleSource("X")
        chase.setModule(edited)
        XCTAssertEqual(chase.module(LocalSettings.self).mutes.sources, ["X"])
    }

    func testSpeechPolicy() {
        let now = Date()
        let clusters = LocalMerger().merge(LocalSamples.feed(now: now).items)
        let urgent = clusters[0]
        let you = GeoPoint(lat: 47.925, lon: -97.03)
        var policy = LocalSpeechPolicy(settings: LocalSpeechSettings(enabled: true))
        XCTAssertTrue(policy.shouldSpeak(urgent, alreadySpoken: [], you: you, now: now))
        XCTAssertFalse(policy.shouldSpeak(urgent, alreadySpoken: [urgent.id], you: you, now: now))
        XCTAssertFalse(policy.shouldSpeak(urgent, alreadySpoken: [], you: GeoPoint(lat: 41.26, lon: -96.05), now: now))
        XCTAssertFalse(policy.shouldSpeak(urgent, alreadySpoken: [], you: you, now: now.addingTimeInterval(3600)))
        policy.settings.enabled = false
        XCTAssertFalse(policy.shouldSpeak(urgent, alreadySpoken: [], you: you, now: now))
        let text = LocalSpeechPolicy(settings: LocalSpeechSettings()).spokenText(urgent, you: you)
        XCTAssertTrue(text.hasPrefix("Local report from 2 sources"), text)
        XCTAssertFalse(text.contains("http"))
        XCTAssertLessThan(LocalSpeechSettings().priority, 8, "must stay below tornado warnings")
    }

    func testManifestAndMapLayer() throws {
        let m = LocalInfo.manifest
        XCTAssertEqual(m.sections.first?.id, "feed.local")
        XCTAssertFalse(m.sections.first!.isPlaceholder)
        var registry = ModuleRegistry()
        try registry.register(ModuleManifest(id: "foundation", name: "F", sections: [
            ModuleSection(id: "feed.local", tab: .feed, title: "Local", systemImage: "megaphone", isPlaceholder: true)]))
        try registry.register(m)
        XCTAssertEqual(registry.owner(ofSection: "feed.local")?.id, "local")
        XCTAssertEqual(registry.mapLayers(in: .weather).map(\.id), ["local.reports"])

        let geo = LocalMapLayer.geoJSON(LocalMerger().merge(LocalSamples.feed().items))
        let obj = try JSONSerialization.jsonObject(with: geo) as! [String: Any]
        XCTAssertEqual(obj["type"] as? String, "FeatureCollection")
        XCTAssertEqual((obj["features"] as? [Any])?.count, 4)
    }

    /// The example item from `engine/FEED_FORMAT.md` (spec 05) decodes and reads well.
    func testEngineFeedExampleDecodes() throws {
        let json = """
        {"format": "ultimate-chase-feed", "version": 1, "feed": "local-reports", "generated": "2026-12-11T20:06:12Z",
         "items": [{"id": "x:1866000000000000001", "source": "Omaha Scanner", "sourceKind": "x", "sourceId": "x-watch-list",
          "author": "@OmahaScanner", "text": "Two people trapped after a rollover on Highway 36 near Bennington",
          "postedAt": "2026-12-11T20:05:00Z", "fetchedAt": "2026-12-11T20:06:12Z",
          "url": "https://x.com/OmahaScanner/status/1866000000000000001", "hasPhoto": true, "hasVideo": false,
          "place": {"name": "Bennington, NE", "lat": 41.3676, "lon": -96.1617, "precision": "town",
                    "town": "Bennington", "county": "Douglas", "countyFIPS": "31055", "state": "NE"},
          "urgency": 3, "urgencyLabel": "top", "keywordsMatched": ["trapped", "rollover"],
          "clusterId": "x:1866000000000000001", "timeApproximate": false,
          "alsoFrom": [{"id": "facebook:pfbid0abc", "source": "Douglas County Sheriff", "sourceKind": "facebook"}]},
          {"id": "rss:abc", "source": "County EM", "sourceKind": "rss", "text": "Road closed 3 mi SW of Larimore",
           "postedAt": "2026-12-11T20:01:00Z", "fetchedAt": "2026-12-11T20:02:00Z", "hasPhoto": false, "hasVideo": false,
           "place": {"name": "3 mi SW of Larimore, ND", "lat": 47.87, "lon": -97.68, "precision": "offset",
                     "county": "Grand Forks", "state": "ND"},
           "urgency": 2, "urgencyLabel": "high", "keywordsMatched": [], "clusterId": "rss:abc"},
          {"id": "facebook:z", "source": "Cass County Sheriff", "sourceKind": "facebook", "text": "Ground blizzard, no travel",
           "postedAt": "2026-12-11T20:00:00Z", "fetchedAt": "2026-12-11T20:03:00Z", "hasPhoto": false, "hasVideo": false,
           "place": {"name": "Cass County, ND", "lat": 46.93, "lon": -97.25, "precision": "area", "county": "Cass", "state": "ND"},
           "urgency": 2, "urgencyLabel": "high", "keywordsMatched": ["blizzard"], "clusterId": "facebook:z"}]}
        """
        let feed = try JSONDecoder.chaseKit.decode(RemoteFeed<LocalReport>.self, from: Data(json.utf8))
        XCTAssertEqual(feed.items.count, 3)
        let a = feed.items[0]
        XCTAssertEqual(a.sourceKind, .x)
        XCTAssertEqual(a.place?.label, "Bennington, Douglas Co., NE")
        XCTAssertEqual(a.place?.resolvedCounty?.fips, "31055")
        XCTAssertEqual(UrgencyRanker().rank(a).level, .critical)
        XCTAssertEqual(feed.items[1].place?.precision, .exact)
        XCTAssertEqual(feed.items[1].place?.label, "3 mi SW of Larimore, Grand Forks Co., ND")
        XCTAssertEqual(feed.items[2].place?.precision, .area)
        XCTAssertEqual(feed.items[2].place?.label, "Cass County, ND")
    }
}
