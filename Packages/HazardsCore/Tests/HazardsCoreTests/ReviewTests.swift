import XCTest
import StormRadioCore
import MapCore
import LocalCore
@testable import HazardsCore

/// One test for each thing the review of pull request 43 found.
final class ReviewTests: XCTestCase {
    let now = sampleTime
    let home = GeoPoint(lat: 47.5, lon: -98.0)
    func at(_ e: Double, _ n: Double) -> GeoPoint { Geo.unproject(.init(x: e, y: n), origin: home) }
    func road(_ id: String, _ route: String?, _ p: [(Double, Double)], _ k: RoadReportKind = .closed, dir: Double? = nil) -> RoadReport {
        RoadReport(id: id, state: .nd, kind: k, condition: k == .closed ? .closed : .normal, route: route, direction: dir, title: "t", lines: [p.map { at($0.0, $0.1) }])
    }
    func ahead(_ r: [RoadReport], from: GeoPoint? = nil, heading: Double = 0) -> [RoadAheadHit] {
        RoadIndex(reports: r).ahead(AheadContext(position: from ?? home, heading: heading, speedMPH: 60), now: now, sameRoadMiles: 10, straightMiles: 5)
    }
    func id(_ h: RoadAheadHit) -> String { RoadAheadWords.alert(h, age: 0, layerID: "x").id }

    func testSecondClosureIsItsOwnAlertButTouchingPiecesAreOne() throws {
        let r = [road("k", "US 2", [(0, -20), (0, 20)], .condition), road("b", "US 2", [(0, 3), (0, 4)]), road("a", "US 2", [(0, 4), (0, 5)]), road("c", "US 2", [(0, 7), (0, 8)])]
        let first = try XCTUnwrap(ahead(r).first), second = try XCTUnwrap(ahead(r, from: at(0, 5.2)).first)
        XCTAssertEqual(first.group, "a", "two pieces that touch")
        XCTAssertEqual(first.miles, 3, accuracy: 0.05)
        XCTAssertEqual(second.group, "c")
        XCTAssertNotEqual(id(first).replacingOccurrences(of: ".far", with: ".near"), id(second))
        XCTAssertEqual(id(try XCTUnwrap(ahead(r, from: at(0, 3.5)).first)), id(try XCTUnwrap(ahead(r, from: at(0, 4.5)).first)), "said once, not for every piece")
    }

    func testNorthDakotaAlertDirection() throws {
        let json = Data("""
        {"type":"FeatureCollection","features":[{"type":"Feature","id":1,"geometry":{"type":"Point","coordinates":[-98.0,48.05]},"properties":{"HwyName":"2E","HwyDesc":"US 2","Direction":"E",
        "ConditionDesc":"Closed / Blocked","Comment":"Road blocked by crash","MapIconID":"closed-blocked","EffectiveUntil":"2026-12-23T23:00:00"}}]}
        """.utf8)
        func us2(_ dir: Double?) -> RoadReport {
            RoadReport(id: "r", state: .nd, kind: .condition, route: "US 2", direction: dir, title: "x", lines: [[GeoPoint(lat: 48.05, lon: -98.2), GeoPoint(lat: 48.05, lon: -97.8)]])
        }
        XCTAssertNil(try NorthDakota.alerts(json, now: now).first?.direction)
        let undivided = try NorthDakota.alerts(json, now: now, roads: [us2(nil)])
        XCTAssertNil(undivided.first?.direction)
        XCTAssertEqual(ahead(undivided, from: GeoPoint(lat: 48.05, lon: -97.94), heading: 270).count, 1, "the driver coming the other way")
        XCTAssertEqual(try NorthDakota.alerts(json, now: now, roads: [us2(90), us2(270)]).first?.direction, 90, "divided there")
    }

    func testSouthDakotaCounties() throws {
        func f(_ name: String, _ r: String) -> String { #"{"type":"Feature","geometry":null,"properties":{"jurisdiction":"\#(name)","restriction":"\#(r)","start_time":1797900000,"end_time":null}}"# }
        let data = Data("{\"features\":[\(f("Brown County", "No Travel Advised")),\(f("Day County", "roads_closed")),\(f("Rosebud Reservation", "No Travel Advised"))]}".utf8)
        let r = try SouthDakota.areas(data)
        XCTAssertEqual(r.reports.map(\.kind), [.noTravel, .closed])
        XCTAssertEqual(r.undrawn, ["No travel advised: Rosebud Reservation"])
        let aberdeen = GeoPoint(lat: 45.46, lon: -98.48)
        XCTAssertEqual(ahead(r.reports, from: aberdeen).first?.place, .on)
        XCTAssertEqual(try SouthDakota.areas(Data(#"{"features":[]}"#.utf8)).reports.count, 0)
        let roads = StateRoads(state: .sd, reports: [], checked: now, undrawn: r.undrawn)
        let status = RoadFeedStatus(state: .sd, roads: roads, lastTry: now)
        XCTAssertFalse(status.isTrustworthy(now: now))
        XCTAssertEqual(status.summary(now: now), "Not on the map: No travel advised: Rosebud Reservation. Checked just now.")
        let store = HazardStore()
        store.set(roads, triedAt: now)
        XCTAssertTrue(store.problemText(states: [.sd], now: now)?.contains("Rosebud") ?? false)
    }

    func testIowaDetourIsNotClosed() throws {
        let r = try CastleRock.roads(fixture("ia_detour.json"), state: .ia, now: now).reports
        XCTAssertEqual(r.first?.kind, .closed)
        XCTAssertEqual(r.first?.lines.count, 0, "the only line is the detour")
        XCTAssertNotNil(r.first?.point)
    }

    func testClosedWords() {
        for s in ["All lanes closed.", "Both lanes closed", "All northbound lanes closed", "Northbound lanes are closed", "All lanes are closed due to a crash", "All lanes blocked", "Interstate blocked", "Road closure", "Full closure",
                  "I-29 from Exit 138 to Exit 161 is closed", "Exit 45 to Exit 60 closed", "Between Exit 45 and the rest area the road is closed", "I-29 between Exit 5 and Exit 9 is closed",
                  "Highway shut down", "I-94 blocked", "US 52 is blocked", "I-29 northbound blocked", "All traffic blocked", "I-94 mainline closed", "Ramp at Exit 5 and mainline closed", "Travel prohibited", "Road closed at Exit 45", "Ramp and road closed", "Exit ramp closed. Road closed ahead", "Traffic blocked in both directions",
                  "The road will be closed until further notice", "CLOSED TO ALL TRAFFIC", "Interstate 29 is closed", "Roads are impassible"] {
            XCTAssertTrue(RoadText.saysClosed(s), s)
        }
        for s in ["Exit ramp from I-80 to US 77 is closed", "Ramp to I-29 closed", "Left lane from Exit 1 to Exit 3 closed", "Exit 161 is closed", "Exit 5 and Exit 6 closed",
                  "Rest area between Exit 5 and Exit 9 is closed", "Hailstone rest area closed for interior remodel", "Weigh station closed", "Right lane blocked", "Right lane on I-94 blocked", "Exit ramp to US 52 blocked", "Left lane of I-94 mainline closed", "Lane closure", "No road closures",
                  "Lane and shoulder closed", "Northbound left lane closed", "Closure lifted", "Exit ramp partially closed due to road construction work", "The road will be closed Monday", "Exit ramp closure"] {
            XCTAssertFalse(RoadText.saysClosed(s), s)
        }
        XCTAssertEqual(SouthDakota.condition("no_travel_advised"), .noTravel)
        XCTAssertFalse(RoadText.saysNoTravel("No travel restrictions"))
        XCTAssertFalse(RoadText.saysNoTravel("No travel delays"))
        XCTAssertTrue(RoadText.saysNoTravel("No travel advisory"))
        XCTAssertEqual(RoadText.routeKey("Nebraska Highway 77", state: .ne), "NE77")
        XCTAssertNil(J.num("nan"))
    }

    func testWhiteoutKnowsClosures() throws {
        let store = HazardStore()
        store.set(StateRoads(state: .nd, reports: [road("c", "ND 1", [(0, 0.7), (0, 7)])], checked: now), triedAt: now)
        let w = WinterStore(roads: store, bridges: { BridgeList(data: Data()) }, towns: { [] })
        w.setObs([RoadOb(id: "x", name: "X", point: home, time: now, visibilityMiles: 0.1)], from: StationFeeds.minnesotaURL)
        let past = Refuge(kind: .restArea, name: "Past rest area", point: at(0, 8)), side = Refuge(kind: .restArea, name: "Side rest area", point: at(-12, 0))
        let c = AheadContext(position: home, heading: 0, speedMPH: 40)
        w.setRefuges([past, side], key: "ND")
        let a = try XCTUnwrap(w.whiteoutAlerts(c, now: now, layerID: "w").first)
        XCTAssertTrue(a.spoken.contains("Side rest area"), a.spoken)
        XCTAssertFalse(a.spoken.contains("Past"), a.spoken)
        XCTAssertEqual(w.places(near: home, now: now).map(\.pastClosure), [false, true])
        w.setRefuges([past], key: "ND")
        let only = try XCTUnwrap(w.whiteoutAlerts(c, now: now, layerID: "w").first)
        XCTAssertTrue(only.spoken.hasSuffix("all seem to be past a road reported closed."), only.spoken)
        var gate = DrivingAlertGate()
        let said = gate.next([only] + store.roadAlerts(c, now: now, layerID: "r"), now: now, mayTalk: true).say
        XCTAssertEqual(said?.layerID, "r", "the closed road is said first")
    }

    func testClosedNorthDakotaRestAreas() throws {
        let stops = try NorthDakota.closedRestAreas(fixture("nd_alerts.json"), now: now)
        XCTAssertFalse(stops.isEmpty)
        let store = HazardStore()
        store.set(StateRoads(state: .nd, reports: [], checked: now, closedStops: stops), triedAt: now)
        let w = WinterStore(roads: store, towns: { [] })
        let hailstone = [Refuge(kind: .restArea, name: "Hailstone Creek - E. Bound", point: GeoPoint(lat: 46.86038, lon: -101.6031)),
                         Refuge(kind: .restArea, name: "Hailstone Creek - W. Bound", point: GeoPoint(lat: 46.86247, lon: -101.59013))]
        w.setRefuges(hailstone + [Refuge(kind: .restArea, name: "Mapleton", point: GeoPoint(lat: 46.87781, lon: -97.0877))], key: "ND")
        XCTAssertEqual(w.refuges.map(\.name), ["Mapleton"])
    }

    struct Fake: HazardFetching {
        var answer: @Sendable (URL) throws -> HazardReply
        func fetch(_ url: URL, json body: Data?) async throws -> HazardReply { try answer(url) }
    }

    func testEmptyOrFrozenIsNotNoClosures() async throws {
        let mw = try fixture("midwest_mn.json"), seg = try fixture("sd_segments.json"), con = try fixture("sd_conditions.json")
        let empty = Data(#"{"features":[]}"#.utf8), t = now
        let mn = try await StateLoader(http: Fake { HazardReply(data: $0.host == "services.arcgis.com" ? mw : empty) }).load(.mn, now: t)
        XCTAssertTrue(mn.missing.contains("the closure list"))
        XCTAssertFalse(RoadFeedStatus(state: .mn, roads: mn, lastTry: t).summary(now: t).contains("No closures"))
        func sd(_ frozen: TimeInterval, others: TimeInterval = 0) async throws -> StateRoads {
            try await StateLoader(http: Fake { u in
                if u == SouthDakota.segmentsURL { return HazardReply(data: seg, modified: t.addingTimeInterval(-86400)) }
                if u == SouthDakota.conditionsURL { return HazardReply(data: con, modified: t) }
                return HazardReply(data: empty, modified: u == SouthDakota.eventLinesURL ? t.addingTimeInterval(-frozen) : t.addingTimeInterval(-others))
            }).load(.sd, now: t)
        }
        let fresh = try await sd(60, others: 9900), old = try await sd(36 * 3600)
        XCTAssertTrue(RoadFeedStatus(state: .sd, roads: fresh, lastTry: t).isTrustworthy(now: t))
        XCTAssertFalse(RoadFeedStatus(state: .sd, roads: old, lastTry: t).isTrustworthy(now: t))
        let store = HazardStore()
        store.set(old, triedAt: t)
        XCTAssertEqual(store.shown(now: t).first?.old, true, "still drawn, faded")
    }

    func testNorthDakotaOwnTime() async throws {
        let nd = try fixture("nd_roads.json"), empty = Data(#"{"features":[]}"#.utf8), t = now
        let r = try await StateLoader(http: Fake { HazardReply(data: $0.path.contains("/roads/") ? nd : empty, modified: $0.path.contains("/roads/") ? t.addingTimeInterval(-9000) : t) }).load(.nd, now: t)
        XCTAssertEqual(r.sourceTime, t.addingTimeInterval(-9000))
        XCTAssertTrue(RoadFeedStatus(state: .nd, roads: r, lastTry: t).summary(now: t).hasSuffix("The state last changed its road list 2 hr 30 min ago."))
    }

    func testNorthDakotaAlertsOnALineOrNowhere() throws {
        func f(_ g: String) -> Data { Data(#"{"features":[{"id":"1","geometry":\#(g),"properties":{"AlertTypeID":"nta","TypeDesc":"No Travel Advised","Description":"Cass County"}}]}"#.utf8) }
        XCTAssertEqual(try NorthDakota.travelAlerts(f(#"{"type":"LineString","coordinates":[[-97,47],[-97,48]]}"#)).first?.kind, .noTravel)
        XCTAssertEqual(try NorthDakota.travelAlerts(f("null")).count, 0)
        XCTAssertEqual(try NorthDakota.undrawn(f("null")), ["No Travel Advised: Cass County"])
    }

    func testMinnesotaSteps() throws {
        func mn(_ surface: Int, _ dew: Int) -> RoadOb { RoadOb(id: "m", name: "m", point: home, time: now, surfaceF: Double(surface), airF: 30, dewF: Double(dew), roadStation: true, coarse: true) }
        XCTAssertEqual(BlackIce.assess(mn(27, 27)).risk, .none, "could be 3 degrees apart")
        XCTAssertEqual(BlackIce.assess(mn(27, 30)).risk, .bridges)
        let json = #"{"features":[{"geometry":{"type":"Point","coordinates":[-94,46]},"properties":{"id":"1","name":"A","dataUpdated":1797989000000,"rwisData":[{"name":"VIS_VISIBILITY","value":"0 miles"}]}}]}"#
        XCTAssertNil(try StationFeeds.minnesota(Data(json.utf8)).first?.visibilityMiles)
    }

    func testSlantedCrossingIsQuiet() throws {
        let mine = road("m", "I 29", [(0, -5), (0, 9)], .condition)
        XCTAssertEqual(ahead([mine, road("x", "ND 5", [(-1, -0.23), (1, 3.23)])]).first?.place, .crossing)
        XCTAssertEqual(ahead([mine, road("y", "I 29", [(0, 2), (0.6, 4)])]).first?.place, .ahead, "your own highway bending")
    }
}
