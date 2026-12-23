import XCTest
import StormRadioCore
import HazardsCore
@testable import MapToolsCore

final class MarkedRoadsTests: XCTestCase {
    private let now = Grid.now
    private func mark(_ x: Double, _ y: Double, _ kind: HazardMark.Kind = .flooded, hours: Double = 1) -> HazardMark {
        HazardMark(id: "\(x) \(y)", kind: kind, point: Grid.p(x, y), at: now.addingTimeInterval(-hours * 3600))
    }
    private func hazards(_ m: [HazardMark]) -> RoadHazards { MarkedRoads.hazards(m, near: Grid.p(0, 0), miles: 90, now: now) }
    private func router(_ m: [HazardMark], _ g: Grid = Grid(size: 8)) -> Router { g.router(hazards: hazards(m)) }

    /// The reviewer's case: water marked on the middle road of a route. The next route goes around that road and says so.
    func testWaterOnTheMiddleOfARoute() throws {
        let open = try router([]).route(from: Grid.p(-4, 0), to: Grid.p(5, 0), depart: now)
        let mid = open.edges[open.edges.count / 2], r = router([mark(0.5, 0)])
        XCTAssertEqual(Grid.xy(r.network.line(edge: mid.edge)[0]).x, 0, accuracy: 0.01)
        let around = try r.route(from: Grid.p(-4, 0), to: Grid.p(5, 0), depart: now)
        XCTAssertFalse(around.edges.contains { $0.edge == mid.edge })
        XCTAssertEqual(around.avoids, ["Water you marked 1 hr 0 min ago"])
        XCTAssertFalse(around.cautions.contains { $0.contains("Water you marked") })
        // Only that road.
        XCTAssertEqual(r.conditions.touched.filter { $0.value.blocked }.map(\.key), [Int32(mid.edge)])
        XCTAssertEqual(around.miles, open.miles + 2, accuracy: 0.1)
    }

    /// One mark isn't a check: every kind stays "not checked", alone and next to the states' reports.
    func testAMarkIsNotACheck() throws {
        let h = hazards([mark(0.5, 0), mark(2.5, 1, .muddy)])
        XCTAssertTrue(h.checks.isEmpty)
        let r = try router([mark(0.5, 0), mark(2.5, 1, .muddy)]).route(from: Grid.p(-4, 0), to: Grid.p(5, 0), depart: now)
        for k in ["flooded roads", "mud on dirt roads", "road closures"] { XCTAssertTrue(r.notChecked.contains { $0.hasPrefix("Not checked: \(k)") }, "\(r.notChecked)") }
        let both = h.merged(with: RoadHazards(checks: [.closures: .current(asOf: now)]))
        XCTAssertFalse(both.check(.flooding).isCurrent)
        XCTAssertFalse(both.check(.mud).isCurrent)
    }

    func testAges() {
        func ids(_ k: HazardMark.Kind, _ h: Double) -> Int { hazards([mark(1, 1, k, hours: h)]).items.count }
        XCTAssertEqual([0, 47.9, 48.1].map { ids(.flooded, $0) }, [1, 1, 0])
        XCTAssertEqual([0, 71.9, 72.1].map { ids(.muddy, $0) }, [1, 1, 0])
        XCTAssertEqual(ids(.flooded, -24), 0, "a mark from the future")
        XCTAssertTrue(MarkedRoads.hazards([mark(0, 0)], near: Grid.p(100, 0), miles: 90, now: now).items.isEmpty)
    }

    func testMudIsSlowNotClosed() throws {
        let r = router([mark(0.5, 0, .muddy)]), open = router([])
        let e = try XCTUnwrap(r.network.snap(Grid.p(0.5, 0))).edge
        XCTAssertNil(r.conditions.blocked(r.network, e))
        XCTAssertEqual(try XCTUnwrap(r.conditions.seconds(r.network, e)) - 2, 2 * (try XCTUnwrap(open.conditions.seconds(r.network, e)) - 2), accuracy: 0.1)
    }

    /// On the road you're on (it can be miles long): not through the water, but the other way is fine.
    func testWaterOnTheRoadYouAreOn() throws {
        let long = Grid.graph([.init(a: (0, 0), b: (6, 0), name: "Long"), .init(a: (0, 0), b: (0, 2), name: "A"), .init(a: (0, 2), b: (6, 2), name: "Top"),
                               .init(a: (6, 0), b: (6, 2), name: "B")]) { _, _ in true }
        let net = RoadNetwork([long])
        func go(_ from: Double, _ to: (Double, Double), _ m: [HazardMark]) throws -> Route {
            try Router(network: net, hazards: hazards(m), now: now).route(from: Grid.p(from, 0), to: Grid.p(to.0, to.1), depart: now)
        }
        XCTAssertEqual(try go(2, (6, 1), []).miles, 5, accuracy: 0.05)
        let back = try go(2, (6, 1), [mark(4, 0)])
        XCTAssertEqual(back.miles, 2 + 2 + 6 + 1, accuracy: 0.05)
        XCTAssertEqual(back.avoids, ["Water you marked 1 hr 0 min ago"])
        // The water is on the part that isn't driven.
        XCTAssertFalse(back.cautions.contains { $0.contains("Water") })
        // Both ends on this road, with the water between them, and a place past the water from the far side.
        XCTAssertEqual(try go(2, (5, 0), [mark(4, 0)]).miles, 2 + 2 + 6 + 2 + 1, accuracy: 0.05)
        XCTAssertEqual(try go(2, (3, 0), [mark(4, 0)]).miles, 1, accuracy: 0.05)
        XCTAssertThrowsError(try go(3, (0, 1), [mark(4, 0), mark(2, 0)]))
        // Right at the water nobody knows which side you're on: both ways stay, and it's mentioned.
        XCTAssertTrue(try go(4, (6, 1), [mark(4.01, 0)]).cautions.contains { $0.contains("Water you marked") })
    }

    func testJunctionOtherSideAndCopies() {
        // On a junction: every road that meets there.
        let r = router([mark(1, 0)])
        XCTAssertEqual(r.conditions.touched.filter { $0.value.blocked }.count, 4)
        // Both sides of a divided highway.
        let divided = RoadNetwork([Grid.graph([.init(a: (0, 0), b: (4, 0), flags: .onewayForward, name: "I 29"), .init(a: (0, 1), b: (4, 1), name: "Other")])])
        XCTAssertEqual(RoadWater.roads(at: Grid.p(2, 0), in: divided).count, 1)
        // The same road in two states' files.
        let nd = Grid.graph([.init(a: (0, 0), b: (4, 0), name: "Line Road"), .init(a: (0, 0), b: (0, 1), name: "A")], state: "ND") { _, _ in true }
        let mn = Grid.graph([.init(a: (0, 0), b: (2, 0), name: "Line Road"), .init(a: (2, 0), b: (4, 0), name: "Line Road")], state: "MN") { _, _ in true }
        let net = RoadNetwork([nd, mn]), c = RoadConditions(network: net, hazards: hazards([mark(1, 0)]), now: now)
        XCTAssertTrue(c.touched[0]?.blocked == true && c.touched[2]?.blocked == true)
        XCTAssertNil(c.touched[1])
    }

    /// A mark that isn't on any road here is said with every route. One outside the loaded roads isn't.
    func testMarkOffTheRoads() throws {
        let r = try router([mark(0.5, 0.5)]).route(from: Grid.p(-4, 0), to: Grid.p(5, 0), depart: now)
        XCTAssertTrue(r.notChecked.contains { $0.contains("a route may use it: Water you marked") }, "\(r.notChecked)")
        XCTAssertFalse(router([mark(40, 0.5)]).conditions.gaps.contains { $0.contains("Water") })
    }

    func testEscapeGoesAround() throws {
        // Storm from the west: the way south is under water.
        let g = Grid(size: 20), s = Grid.storm(-10, 0, toward: 90, mph: 30)
        let marks = (1...4).map { mark(0, -Double($0) - 0.5) }
        let c = EscapeCheck.run(from: Grid.p(0, 0), heading: nil, storm: s, others: OtherStorms(storms: [s], warnings: now, radar: now), router: g.router(hazards: hazards(marks)), now: now)
        guard case .options(let o) = c.outcome else { return XCTFail("\(c.why)") }
        let wet = Set(router(marks, g).conditions.water.keys)
        XCTAssertEqual(wet.count, 4)
        for x in o { XCTAssertTrue(x.route.edges.allSatisfy { !wet.contains(Int32($0.edge)) }) }
    }

    /// The reviewer's drive on the real ND and MN roads, Grand Forks to Grafton (set ROUTING_DIR).
    func testRealRoads() throws {
        guard let d = ProcessInfo.processInfo.environment["ROUTING_DIR"] else { throw XCTSkip("no ROUTING_DIR") }
        let net = RoadNetwork(try ["ND", "MN"].map { try RoadGraph(contentsOf: URL(fileURLWithPath: "\(d)/\($0)/routing/routing-\($0.lowercased()).json")) })
        let a = GeoPoint(lat: 47.92, lon: -97.03), b = GeoPoint(lat: 48.41, lon: -97.41)
        let open = try Router(network: net, now: now).route(from: a, to: b, depart: now)
        let e = open.edges[open.edges.count / 2].edge, l = net.line(edge: e), p = l[l.count / 2]
        let h = MarkedRoads.hazards([HazardMark(kind: .flooded, point: p, at: now)], near: a, miles: 90, now: now)
        let r = Router(network: net, hazards: h, now: now), again = try r.route(from: a, to: b, depart: now)
        print("REAL \(open.miles) mi, around \(again.miles) mi, avoids \(again.avoids), blocked \(r.conditions.water.keys.map { net.name(edge: Int($0)) })")
        XCTAssertFalse(again.edges.contains { r.conditions.water[Int32($0.edge)] != nil || $0.edge == e })
        XCTAssertEqual(again.avoids, ["Water you marked just now"])
        XCTAssertTrue(again.notChecked.contains { $0.hasPrefix("Not checked: flooded roads") })
    }
}
