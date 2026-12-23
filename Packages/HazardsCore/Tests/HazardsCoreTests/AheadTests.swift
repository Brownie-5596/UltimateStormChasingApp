import XCTest
import StormRadioCore
import MapCore
@testable import HazardsCore

final class AheadTests: XCTestCase {
    /// A made-up spot on the plains; `at(east, north)` is that many miles from it.
    let home = GeoPoint(lat: 47.5, lon: -98.0)
    func at(_ e: Double, _ n: Double) -> GeoPoint { Geo.unproject(.init(x: e, y: n), origin: home) }
    func ctx(_ heading: Double) -> AheadContext { AheadContext(position: home, heading: heading, speedMPH: 60) }
    func road(_ route: String?, _ pts: [(Double, Double)], _ kind: RoadReportKind = .closed, dir: Double? = nil, starts: Date? = nil) -> RoadReport {
        RoadReport(id: "t-\(route ?? "none")-\(kind.rawValue)-\(pts[0].1)", state: .nd, kind: kind, condition: kind == .closed ? .closed : .normal, route: route, direction: dir,
                   title: "t", starts: starts, lines: [pts.map { at($0.0, $0.1) }])
    }
    func find(_ r: [RoadReport], heading: Double = 0) -> [RoadAheadHit] {
        RoadIndex(reports: r).ahead(ctx(heading), now: sampleTime, sameRoadMiles: 10, straightMiles: 5)
    }

    func testClosedStraightAhead() throws {
        let h = try XCTUnwrap(find([road("ND 18", [(0, 3), (0, 9)])]).first)
        XCTAssertEqual(h.place, .ahead)
        XCTAssertEqual(h.miles, 3, accuracy: 0.05)
        XCTAssertTrue(find([road("ND 18", [(0, 3), (0, 9)])], heading: 180).isEmpty, "it's behind you")
    }

    func testSameHighwayAroundACurve() throws {
        let known = road("US 2", [(0, -5), (0, 2), (4, 6)], .condition)
        let h = try XCTUnwrap(find([known, road("US 2", [(4, 6), (9, 6)])]).first)
        XCTAssertEqual(h.miles, 7.2, accuracy: 0.2)
        XCTAssertTrue(find([road("US 2", [(4, 6), (9, 6)])]).isEmpty, "without knowing the road, 4 miles to the side isn't ahead")
    }

    func testParallelRoadAndOtherSide() {
        XCTAssertTrue(find([road("ND 1", [(1, -5), (1, 9)])]).isEmpty, "the next section road over")
        let i29 = road("I 29", [(0, -5), (0, 9)], .condition, dir: 0)
        XCTAssertTrue(find([i29, road("I 29", [(-0.02, 2), (-0.02, 5)], dir: 180)]).isEmpty, "southbound side only")
        XCTAssertFalse(find([i29, road("I 29", [(0, 2), (0, 5)], dir: 0)]).isEmpty)
        XCTAssertTrue(find([i29, road("Old Mill Road", [(0.12, 0.5), (0.12, 5)])]).isEmpty, "a road beside the interstate")
    }

    func testCrossingIsQuiet() throws {
        let h = try XCTUnwrap(find([road("ND 200", [(-4, 1.5), (4, 1.5)])]).first)
        XCTAssertEqual(h.place, .crossing)
        XCTAssertFalse(RoadAheadWords.alert(h, age: 0, layerID: "x").speak)
    }

    func testOnItAndPlanned() throws {
        XCTAssertEqual(find([road("ND 18", [(0, -3), (0, 3)])]).first?.place, .on)
        XCTAssertTrue(find([road("ND 18", [(0, 2), (0, 5)], starts: sampleTime.addingTimeInterval(7200))]).isEmpty)
    }

    func testNoTravelArea() throws {
        var a = RoadReport(id: "a", state: .nd, kind: .noTravel, title: "No travel advised")
        a.areas = [GeoPolygon(outer: [at(-20, 3), at(20, 3), at(20, 30), at(-20, 30)])]
        XCTAssertEqual(try XCTUnwrap(find([a]).first).miles, 3, accuracy: 0.05)
        a.areas = [GeoPolygon(outer: [at(-20, -3), at(20, -3), at(20, 30), at(-20, 30)])]
        XCTAssertEqual(find([a]).first?.place, .on)
    }

    func testRealNebraskaClosure() throws {
        // Northbound on US 77 a few miles south of the closure of December 22, 2026.
        let r = try CastleRock.roads(fixture("ne_events.json"), state: .ne, now: sampleTime).reports
        let south = try XCTUnwrap(r.first { $0.id == "ne-CARSx-5383" }?.lines.flatMap { $0 }.min { $0.lat < $1.lat })
        let you = Geo.destination(from: south, bearingDegrees: 180, miles: 3)
        let c = AheadContext(position: you, heading: 0, speedMPH: 60)
        let hit = try XCTUnwrap(RoadIndex(reports: r).ahead(c, now: sampleTime, sameRoadMiles: 10, straightMiles: 5).first)
        XCTAssertEqual(hit.report.routeKey, "US77")
        let a = RoadAheadWords.alert(hit, age: 60, layerID: "hazards.closures")
        XCTAssertEqual(a.spoken, "Road closed ahead on U S 77, in 3 miles.")
        XCTAssertTrue(a.speak)
        XCTAssertEqual(RoadAheadWords.alert(hit, age: 2400, layerID: "x").spoken, "Road closed ahead on U S 77, in 3 miles. That report is 40 minutes old.")
    }
}

final class StatusTests: XCTestCase {
    let now = sampleTime
    func roads(_ r: [RoadReport] = [], checked: TimeInterval, source: TimeInterval? = nil, backup: Bool = false, missing: [String] = []) -> StateRoads {
        StateRoads(state: .nd, reports: r, checked: now.addingTimeInterval(checked), sourceTime: source.map { now.addingTimeInterval($0) }, backup: backup, missing: missing)
    }
    func text(_ r: StateRoads?, tried: Bool = true) -> String { RoadFeedStatus(state: .nd, roads: r, lastTry: tried ? now : nil).summary(now: now) }

    func testNoClosuresOnlyWhenReallyChecked() {
        XCTAssertEqual(text(roads(checked: -120)), "No closures reported. Checked 2 min ago.")
        for r in [nil, roads(checked: -3600), roads(checked: -60, source: -7 * 3600), roads(checked: -60, backup: true), roads(checked: -60, missing: ["the closure list"])] {
            XCTAssertFalse(text(r).contains("No closures"), text(r))
            XCTAssertFalse(RoadFeedStatus(state: .nd, roads: r, lastTry: now).isTrustworthy(now: now))
        }
        XCTAssertEqual(text(nil), "Couldn't check. Roads may be closed.")
        // The state's own files can be an hour old on a quiet day.
        XCTAssertTrue(RoadFeedStatus(state: .nd, roads: roads(checked: -60, source: -3600)).isTrustworthy(now: now))
        XCTAssertFalse(RoadFeedStatus(state: .sd, roads: roads(checked: -60, source: -3600)).isTrustworthy(now: now), "South Dakota's files never stop for an hour")
    }

    func testAFailureKeepsTheOldCopyWithItsAge() {
        let store = HazardStore()
        let closed = RoadReport(id: "c", state: .nd, kind: .closed, condition: .closed, title: "I 29: Closed", point: GeoPoint(lat: 47, lon: -97))
        store.set(roads([closed], checked: -2400), triedAt: now.addingTimeInterval(-2400))
        XCTAssertNil(store.problemText(states: [.nd], now: now.addingTimeInterval(-2300)))
        store.fail(.nd, "x", at: now)
        XCTAssertEqual(store.shown(now: now).first?.old, true)
        XCTAssertEqual(store.problemText(states: [.nd, .sd], now: now), "Road reports: ND is from 40 min ago. Roads may be closed without showing here.")
        XCTAssertTrue(RoadCard.make(closed, status: store.status(.nd), now: now, layerID: "x").subtitle?.hasPrefix("OLD") ?? false)
        XCTAssertTrue(store.shown(now: now.addingTimeInterval(13 * 3600)).isEmpty)
    }

    func testPolling() {
        XCTAssertEqual(HazardPolling.interval(driving: true, mapOpen: false, monitoring: true, saving: true), 300)
        XCTAssertNil(HazardPolling.interval(driving: false, mapOpen: false, monitoring: false, saving: false))
        XCTAssertTrue(HazardPolling.isDue(RoadFeedStatus(state: .nd, lastTry: now.addingTimeInterval(-130), error: "x"), every: 900, now: now))
        XCTAssertFalse(HazardPolling.isDue(RoadFeedStatus(state: .nd, lastTry: now.addingTimeInterval(-130)), every: 300, now: now))
    }

    func testStatesNear() {
        XCTAssertEqual(HazardState.near(GeoPoint(lat: 47.9, lon: -97.0), miles: 60), [.nd, .mn])
        XCTAssertTrue(HazardState.near(GeoPoint(lat: 41.3, lon: -96.0), miles: 60).contains(.ia))
    }
}

/// Each state fails alone, and the backup says it's a backup.
final class LoaderTests: XCTestCase {
    struct Fake: HazardFetching {
        var answers: @Sendable (URL) throws -> Data
        func fetch(_ url: URL, json body: Data?) async throws -> HazardReply { HazardReply(data: try answers(url), modified: sampleTime) }
    }

    func testBackupAndMissing() async throws {
        let mw = try fixture("midwest_mn.json"), nd = try fixture("nd_roads.json")
        let ne = try await StateLoader(http: Fake { url in
            guard url.host == "services.arcgis.com" else { throw HazardFeedError.http(500) }
            return mw
        }).load(.ne, now: sampleTime)
        XCTAssertTrue(ne.backup)
        XCTAssertFalse(RoadFeedStatus(state: .ne, roads: ne).isTrustworthy(now: sampleTime))
        let part = try await StateLoader(http: Fake { url in
            guard url.path.contains("roads") else { throw HazardFeedError.http(500) }
            return nd
        }).load(.nd, now: sampleTime)
        XCTAssertEqual(part.missing.count, 2)
        do {
            _ = try await StateLoader(http: Fake { _ in throw HazardFeedError.http(503) }).load(.sd, now: sampleTime)
            XCTFail("should have failed")
        } catch { XCTAssertEqual(error as? HazardFeedError, .http(503)) }
    }

    func testMapData() throws {
        let r = try CastleRock.roads(fixture("ne_events.json"), state: .ne, now: sampleTime).reports
        let shown = [(roads: StateRoads(state: .ne, reports: r, checked: sampleTime), old: false)]
        let c = try J.features(RoadGeoJSON.closures(shown, now: sampleTime), "x")
        XCTAssertGreaterThan(c.count, 8)
        XCTAssertEqual(try J.features(RoadGeoJSON.conditions(shown, now: sampleTime, showNormal: false), "x").count, 0)
        XCTAssertGreaterThan(try J.features(RoadGeoJSON.conditions(shown, now: sampleTime, showNormal: true), "x").count, 8)
    }
}
