import XCTest
import StormRadioCore
@testable import HazardsCore

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(name)"))
}
/// When the samples were downloaded: 7:35 PM Central on December 22, 2026.
let sampleTime = Date(timeIntervalSince1970: 1_797_989_700)

/// Trimmed copies of what each feed really sent on December 22, 2026.
final class FeedTests: XCTestCase {
    func testNorthDakotaRoads() throws {
        let r = try NorthDakota.roads(fixture("nd_roads.json"))
        let snow = try XCTUnwrap(r.first { $0.id == "nd-road-1060" })
        XCTAssertEqual(snow.condition, .partlyCovered)
        XCTAssertEqual(snow.routeKey, "US85")
        XCTAssertNil(snow.direction, "one line for both directions")
        let i29 = r.filter { $0.routeKey == "I29" }
        XCTAssertFalse(i29.isEmpty)
        XCTAssertTrue(i29.allSatisfy { $0.direction == 0 && $0.condition == .normal })
        // Local times are Central.
        XCTAssertEqual(try XCTUnwrap(snow.updated).timeIntervalSince(sampleTime), -3600, accuracy: 86400)
    }

    func testNorthDakotaClosedAndNoTravel() throws {
        func road(_ cat: String, _ desc: String) throws -> RoadReport {
            let json = """
            {"type":"FeatureCollection","features":[{"type":"Feature","id":"1","geometry":{"type":"LineString","coordinates":[[-97.1,47.9],[-97.1,48.0]]},
            "properties":{"HwyDesc":"I 29","Direction":"S","BidirectionalPair":true,"CondDesc":"\(desc)","ConditionCategory":"\(cat)","SegmentName":"x"}}]}
            """
            return try XCTUnwrap(NorthDakota.roads(Data(json.utf8)).first)
        }
        XCTAssertEqual(try road("Red", "Closed").kind, .closed)
        XCTAssertEqual(try road("Red", "Blocked").kind, .closed)
        XCTAssertEqual(try road("RedWhite", "No Travel Advised").kind, .noTravel)
        XCTAssertEqual(try road("Yellow", "Compacted Snow").condition, .ice)
        XCTAssertEqual(try road("Red", "Closed").direction, 180)
        // A color the map adds later still counts by its words.
        XCTAssertEqual(try road("New", "Road Closed").kind, .closed)
    }

    func testNorthDakotaAlerts() throws {
        let r = try NorthDakota.alerts(fixture("nd_alerts.json"), now: sampleTime)
        XCTAssertEqual(r.filter { $0.kind == .crash }.count, 1)
        XCTAssertFalse(r.contains { $0.kind == .closed }, "a closed rest area is not a closed road")
    }

    func testSouthDakota() throws {
        let r = try SouthDakota.conditions(segments: fixture("sd_segments.json"), conditions: fixture("sd_conditions.json"), updated: sampleTime)
        XCTAssertEqual(r.first { $0.id == "sd-road-113096" }?.condition, .ice)
        XCTAssertEqual(r.first { $0.id == "sd-road-113274" }?.lowVisibility, true)
        XCTAssertEqual(SouthDakota.condition("road_closed_event"), .closed)
        XCTAssertEqual(SouthDakota.condition("impassable"), .closed)
        XCTAssertEqual(SouthDakota.condition("no_travel"), .noTravel)
        XCTAssertEqual(SouthDakota.condition("scattered_black_ice"), .ice)
        XCTAssertEqual(SouthDakota.condition("scattered_snow_drifts"), .partlyCovered)
        XCTAssertEqual(SouthDakota.condition("something_new"), .unknown)
        let e = try SouthDakota.events(lines: fixture("sd_event_lines.json"), details: [fixture("sd_obstructions.json"), fixture("sd_roadwork.json")])
        XCTAssertEqual(e.filter { $0.kind == .closed }.count, 4)
        XCTAssertTrue(e.filter { $0.kind == .closed }.allSatisfy { !$0.lines.isEmpty })
        // The closure still shows if none of the description files loaded.
        XCTAssertEqual(try SouthDakota.events(lines: fixture("sd_event_lines.json"), details: []).filter { $0.kind == .closed }.count, 4)
    }

    func testSouthDakotaAllUnknownIsAFailure() throws {
        XCTAssertThrowsError(try SouthDakota.conditions(segments: fixture("sd_segments.json"), conditions: Data(#"{"999":{"road_condition":"dry"}}"#.utf8), updated: nil))
    }

    func testNebraska() throws {
        let (r, partial) = try CastleRock.roads(fixture("ne_events.json"), state: .ne, now: sampleTime)
        XCTAssertFalse(partial)
        let us77 = try XCTUnwrap(r.first { $0.id == "ne-CARSx-5383" })
        XCTAssertEqual(us77.kind, .closed)
        XCTAssertEqual(us77.routeKey, "US77")
        XCTAssertNil(us77.direction)
        // The closed part runs from US 275 to NE 32, north of Winslow. The detour line isn't in it.
        XCTAssertEqual(us77.lines.count, 2)
        let lats = us77.lines.flatMap { $0 }.map(\.lat), lons = us77.lines.flatMap { $0 }.map(\.lon)
        XCTAssertTrue(lats.allSatisfy { $0 > 41.5 && $0 < 41.9 })
        XCTAssertTrue(lons.allSatisfy { $0 > -96.6 && $0 < -96.4 })
        XCTAssertEqual(r.first { $0.id == "ne-CARSx-5385" }?.kind, .crash)
        // "Severe weather" on I-80 whose text says the road is closed.
        XCTAssertEqual(r.first { $0.id == "ne-CARSx-5384" }?.kind, .closed)
        XCTAssertEqual(r.first { $0.id == "ne-NESEG-572516" }?.condition, .normal)
        XCTAssertGreaterThan(try XCTUnwrap(r.first { $0.id == "ne-NESEG-572516" }).lines[0].count, 10)
    }

    func testKansasAndIowa() throws {
        let ks = try CastleRock.roads(fixture("ks_events.json"), state: .ks, now: sampleTime).reports
        XCTAssertEqual(ks.first { $0.id == "ks-KSSEG-81730" }?.condition, .covered)
        XCTAssertEqual(ks.first { $0.id == "ks-KSSEG-81732" }?.condition, .ice)
        XCTAssertEqual(ks.first { $0.id == "ks-KSSEG-81740" }?.ice, true)
        XCTAssertEqual(ks.first { $0.id == "ks-CARS5-12203" }?.kind, .ramp)
        XCTAssertEqual(ks.first { $0.id == "ks-CARS5-9124" }?.kind, .closed, "closed to thru traffic")
        XCTAssertEqual(ks.first { $0.id == "ks-KCSCOUT-915025" }?.kind, .stuck)
        let ia = try CastleRock.roads(fixture("ia_events.json"), state: .ia, now: sampleTime).reports
        XCTAssertTrue(ia.allSatisfy { $0.condition == .normal && !$0.ice })
    }

    func testPlannedClosure() throws {
        let r = try XCTUnwrap(CastleRock.report(id: "x", state: .ia, title: "STARTS JANUARY 11. US 63 in both directions: Road closed.", headline: nil, html: "",
                                                updated: nil, starts: sampleTime.addingTimeInterval(19 * 86400), lines: [], point: GeoPoint(lat: 42, lon: -92.6)))
        XCTAssertEqual(r.routeKey, "US63")
        XCTAssertTrue(r.isPlanned(now: sampleTime))
    }

    func testEmptyOrBrokenIsNotNoClosures() {
        let empty = Data(#"{"data":{"mapFeaturesQuery":{"mapFeatures":[],"error":null}}}"#.utf8)
        XCTAssertThrowsError(try CastleRock.roads(empty, state: .ne, now: sampleTime))
        XCTAssertThrowsError(try CastleRock.roads(Data(#"{"errors":[{"message":"x"}]}"#.utf8), state: .ne, now: sampleTime))
        XCTAssertThrowsError(try NorthDakota.roads(Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)))
        XCTAssertThrowsError(try NorthDakota.roads(Data("<html>".utf8)))
        XCTAssertThrowsError(try Minnesota.events(Data(#"{"message":"down"}"#.utf8)))
        XCTAssertThrowsError(try MidwestConditions.parse(Data(#"{"error":{"code":400}}"#.utf8), state: .mn))
    }

    func testMinnesota() throws {
        let r = try Minnesota.events(fixture("mn_events.json"))
        XCTAssertEqual(r.filter { $0.kind == .closed }.count, 5)
        XCTAssertEqual(r.filter { $0.kind == .ramp }.count, 2)
        XCTAssertEqual(r.first { $0.id == "mn-MSPCAD-173940" }?.kind, .stuck)
        XCTAssertEqual(r.first { $0.id == "mn-MSPCAD-173932" }?.direction, 270)
        let c = try MidwestConditions.parse(fixture("midwest_mn.json"), state: .mn)
        XCTAssertEqual(c.reports.first { $0.id == "mw-MN-105951" }?.condition, .ice)
        XCTAssertEqual(c.reports.first { $0.id == "mw-MN-105835" }?.condition, .covered)
        XCTAssertNotNil(c.read)
    }

    func testWords() {
        for s in ["Road closed.", "Road Closed", "ROAD CLOSED FOR THE SEASON", "The road is closed due to a crash", "Closed to thru traffic", "Bridge closed",
                  "Closed", "Impassable", "I-29 is closed from Fargo to Grand Forks", "Road blocked"] {
            XCTAssertTrue(RoadText.saysClosed(s), s)
        }
        for s in ["Exit ramp closed", "Entrance ramp is closed", "Left lane closed", "Right shoulder closed", "Rest area is closed", "Road may be closed at times",
                  "The road is no longer closed", "Wet pavement"] {
            XCTAssertFalse(RoadText.saysClosed(s), s)
        }
        for s in ["No Travel Advised", "Travel not advised", "TRAVEL NOT RECOMMENDED", "no_travel"] { XCTAssertTrue(RoadText.saysNoTravel(s), s) }
        for s in ["Vehicle in the ditch", "vehicle slide-off", "Jackknifed semi", "Vehicle stalled in lane", "Truck stuck in snow", "Car went off the road"] {
            XCTAssertTrue(RoadText.saysStuck(s), s)
        }
        XCTAssertFalse(RoadText.saysStuck("Traffic light stuck"))
        XCTAssertEqual(RoadText.routeKey("Interstate 80 eastbound", state: .ne), "I80")
        XCTAssertEqual(RoadText.routeKey("SD-30", state: .sd), "SD30")
        XCTAssertEqual(RoadText.routeKey("I-35W", state: .mn), "I35W")
        XCTAssertNil(RoadText.routeKey("S 18th Street", state: .ne))
        XCTAssertEqual(RoadText.spokenRoute("I-29"), "Interstate 29")
        XCTAssertEqual(RoadText.spokenRoute("ND 18"), "N D 18")
    }
}
