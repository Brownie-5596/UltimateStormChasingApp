import XCTest
import StormRadioCore
@testable import MapToolsCore

/// "From" versus "toward": the bug that would send someone the wrong way.
final class MotionTests: XCTestCase {
    /// Each real warning's storm, moved ahead with our motion, must land near where the NWS put it in the next update.
    /// Moved the opposite way it must not.
    func testRealStormsGoWhereWeSayTheyGo() throws {
        let all = try Fixtures.warnings()
        XCTAssertGreaterThan(all.count, 100)
        var forward: [Double] = [], backward: [Double] = [], pairs = 0
        for (_, list) in Dictionary(grouping: all.filter { $0.motion != nil }, by: { ($0.motion!.points.count == 1 ? $0.eventKey : "") }) where !list[0].eventKey.isEmpty {
            let steps = list.filter { $0.motion!.points.count == 1 }.sorted { $0.motion!.time < $1.motion!.time }
            for (a, b) in zip(steps, steps.dropFirst()) {
                let dt = b.motion!.time.timeIntervalSince(a.motion!.time)
                guard dt >= 300, dt <= 1800, a.eventKey == b.eventKey, let s = TrackedStorm(alert: a), s.motion == .moving else { continue }
                var wrong = s
                wrong.towardDegrees = Geo.normalizeDegrees(s.towardDegrees! + 180)
                let real = b.motion!.points[0]
                forward.append(Geo.distanceMiles(s.positions(at: b.motion!.time)[0], real))
                backward.append(Geo.distanceMiles(wrong.positions(at: b.motion!.time)[0], real))
                pairs += 1
            }
        }
        XCTAssertGreaterThan(pairs, 40)
        let better = zip(forward, backward).filter { $0 < $1 }.count
        print("Real warnings: \(pairs) updates, median miss \(forward.sorted()[pairs / 2]) mi with our motion, \(backward.sorted()[pairs / 2]) mi reversed; ours better in \(better)")
        XCTAssertGreaterThan(Double(better) / Double(pairs), 0.95)
        XCTAssertLessThan(forward.sorted()[pairs / 2], 2.5)
    }

    func testWarningFromSouthwestGoesNortheast() throws {
        let m = try XCTUnwrap(StormMotion.parse("2024-04-26T22:38:00-00:00...storm...209DEG...35KT...41.42,-95.57"))
        var a = WeatherAlert(id: "x", event: "Tornado Warning")
        a.motion = m
        let s = try XCTUnwrap(TrackedStorm(alert: a))
        XCTAssertEqual(try XCTUnwrap(s.towardDegrees), 29, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.speedMPH), 40.3, accuracy: 0.1)
        let later = s.positions(at: m.time.addingTimeInterval(1800))[0]
        XCTAssertGreaterThan(later.lat, 41.42)
        XCTAssertGreaterThan(later.lon, -95.57)
        XCTAssertTrue(s.motionText(now: m.time).hasPrefix("Moving northeast at 40 mph"))
    }

    func testRightOfPath() {
        // Going north: east is right. Going east: south is right.
        let north = StormThreat(storm: Grid.storm(0, 0, toward: 0, mph: 30), depart: Grid.now)
        XCTAssertEqual(north.relative(Grid.p(5, 2), at: Grid.now)!.right, 5, accuracy: 0.1)
        XCTAssertEqual(north.relative(Grid.p(5, 2), at: Grid.now)!.along, 2, accuracy: 0.1)
        let east = StormThreat(storm: Grid.storm(0, 0, toward: 90, mph: 30), depart: Grid.now)
        XCTAssertEqual(east.relative(Grid.p(3, -4), at: Grid.now)!.right, 4, accuracy: 0.1)
        // Ten minutes later it's 5 miles on, so the same place is 2 miles behind it.
        XCTAssertEqual(east.relative(Grid.p(3, -4), at: Grid.now.addingTimeInterval(600))!.along, -2, accuracy: 0.1)
    }

    func testMissingMotionIsUnknownNotNorth() throws {
        var a = WeatherAlert(id: "x", event: "Tornado Warning")
        a.sent = Grid.now
        a.geometry = GeoShape(ring: [Grid.p(-3, -3), Grid.p(3, -3), Grid.p(3, 3), Grid.p(-3, 3)])
        let s = try XCTUnwrap(TrackedStorm(alert: a))
        XCTAssertEqual(s.motion, .unknown)
        XCTAssertNil(s.towardDegrees)
        XCTAssertTrue(s.cautions(now: Grid.now).contains { $0.contains("motion isn't known") })
        a.motion = StormMotion.parse("2024-04-26T20:00:00-00:00...storm...000DEG...0KT...41.5,-96.5")
        let parked = try XCTUnwrap(TrackedStorm(alert: a))
        XCTAssertEqual(parked.motion, .nearlyParked)
        XCTAssertNil(parked.towardDegrees)
    }

    func testThreatGrowsWithAge() {
        let fresh = StormThreat(storm: Grid.storm(0, 0, toward: 90, mph: 40), depart: Grid.now)
        let old = StormThreat(storm: Grid.storm(0, 0, toward: 90, mph: 40, age: 1800), depart: Grid.now)
        XCTAssertGreaterThan(old.radius(0), fresh.radius(0) + 4)
        // And it's 20 miles farther on by now.
        XCTAssertEqual(Grid.xy(old.origin).x, 20, accuracy: 0.2)
    }
}
