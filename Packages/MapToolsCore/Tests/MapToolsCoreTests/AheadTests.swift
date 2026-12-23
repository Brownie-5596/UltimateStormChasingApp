import XCTest
import StormRadioCore
@testable import MapToolsCore

final class AheadTests: XCTestCase {
    private let net = RoadNetwork([Grid(size: 15).graph()])

    /// From a junction, the road goes the way you asked, not back the other way.
    func testAheadFromAJunction() throws {
        let net = RoadNetwork([Grid(size: 8).graph()])
        for (h, x, y) in [(0.0, 0.0, 3.0), (90, 3, 0), (180, 0, -3), (270, -3, 0)] {
            let a = try XCTUnwrap(net.ahead(from: Grid.p(1, 1), heading: h, miles: 3)), end = Grid.xy(try XCTUnwrap(a.line.last))
            XCTAssertEqual(end.x, 1 + x, accuracy: x == 0 ? 0.05 : 1.05, "\(h)")
            XCTAssertEqual(end.y, 1 + y, accuracy: y == 0 ? 0.05 : 1.05, "\(h)")
        }
    }

    func testFollowsTheRoad() throws {
        let a = try XCTUnwrap(net.ahead(from: Grid.p(0.3, 0), heading: 90, miles: 10))
        XCTAssertEqual(a.road, "Road 0")
        XCTAssertEqual(a.miles.last!, 10.7, accuracy: 0.05)
        XCTAssertTrue(a.line.allSatisfy { abs(Grid.xy($0).y) < 0.01 && Grid.xy($0).x > 0.29 })
        XCTAssertEqual(try XCTUnwrap(net.ahead(from: Grid.p(0.3, 0), heading: 270)).line.last.map { Grid.xy($0).x }!, -10, accuracy: 0.8)
        XCTAssertNil(net.ahead(from: Grid.p(0.5, 0.5), heading: 90))
    }

    func testBusyRoadCountsOnlyRecentCarsAheadOnThisRoad() {
        let road = RoadAhead(from: Grid.p(0, 0), heading: 90, miles: 10), now = Grid.now
        func cars(_ x: Double, _ y: Double, _ n: Int, age: Double = 60) -> [ChaserTraffic.Car] {
            (0..<n).map { .init(point: Grid.p(x + Double($0) * 0.3, y), time: now.addingTimeInterval(-age)) }
        }
        XCTAssertNil(ChaserTraffic.busy(cars(3, 0, 4), ahead: road, now: now))
        XCTAssertNil(ChaserTraffic.busy(cars(3, 1, 9), ahead: road, now: now), "a mile north")
        XCTAssertNil(ChaserTraffic.busy(cars(-6, 0, 9), ahead: road, now: now), "behind")
        XCTAssertNil(ChaserTraffic.busy(cars(3, 0, 9, age: 1800), ahead: road, now: now), "old")
        let b = ChaserTraffic.busy(cars(3, 0, 6), ahead: road, now: now)
        XCTAssertEqual(b?.cars, 6)
        XCTAssertEqual(b?.miles ?? 0, 3, accuracy: 0.05)
    }

    func testDeadZone() {
        let road = RoadAhead(from: Grid.p(0, 0), heading: 90, miles: 10), now = Grid.now
        func spot(_ x: Double, _ ok: Bool, days: Double) -> SignalMap.Spot { .init(point: Grid.p(x, 0.1), time: now.addingTimeInterval(-days * 86400), worked: ok) }
        XCTAssertNil(SignalMap.deadZone([spot(4, false, days: 5)], ahead: road, now: now))
        let z = SignalMap.deadZone([spot(1, true, days: 5), spot(4, false, days: 5), spot(5.5, false, days: 5)], ahead: road, now: now)
        XCTAssertEqual(z?.miles ?? 0, 4, accuracy: 0.05)
        XCTAssertEqual(z?.length ?? 0, 1.5, accuracy: 0.05)
        XCTAssertNil(SignalMap.deadZone([spot(4, false, days: 5), spot(4.2, false, days: 5), spot(4.1, true, days: 1)], ahead: road, now: now), "it worked there since")
    }

    func testRacingTheStormIsOnlyALastResort() {
        // A fast road straight ahead of the storm, everything else 20 mph.
        let g = Grid(size: 40, edit: { r in
            var r = r
            r.speed = r.a.1 == 0 && r.b.1 == 0 ? 80 : 45
            return r
        })
        let c = EscapeCheck.run(from: Grid.p(0, 0), storm: Grid.storm(-14, 0, toward: 90, mph: 35), router: g.router(), now: Grid.now)
        XCTAssertFalse(c.options.isEmpty)
        for o in c.options { XCTAssertGreaterThan(abs(o.bearing - 90), 34, "\(o.bearing)") }
    }
}
