import XCTest
import StormRadioCore
@testable import MapToolsCore

final class RouterTests: XCTestCase {
    func testStraightDriveTimeAndMiles() throws {
        let r = try Grid().router().route(from: Grid.p(0, 0), to: Grid.p(10, 0), depart: Grid.now)
        XCTAssertEqual(r.miles, 10, accuracy: 0.05)
        // 10 miles at 55 plus a couple of seconds at each junction.
        XCTAssertEqual(r.seconds, 10.0 / 55 * 3600 + 20, accuracy: 6)
        XCTAssertEqual(r.legs.count, 1)
        XCTAssertEqual(r.legs[0].road, "Road 0")
        XCTAssertEqual(r.legs[0].heading, 90, accuracy: 1)
        XCTAssertEqual(r.points.first!.seconds, 0)
        XCTAssertEqual(r.points.last!.seconds, r.seconds, accuracy: 0.01)
        XCTAssertEqual(Grid.xy(r.position(at: r.seconds / 2)).x, 5, accuracy: 0.1)
    }

    func testPartWayAlongARoad() throws {
        let r = try Grid().router().route(from: Grid.p(0.5, 0), to: Grid.p(3.25, 0), depart: Grid.now)
        XCTAssertEqual(r.miles, 2.75, accuracy: 0.03)
        let back = try Grid().router().route(from: Grid.p(0.75, 0), to: Grid.p(0.25, 0), depart: Grid.now)
        XCTAssertEqual(back.miles, 0.5, accuracy: 0.03)
        XCTAssertEqual(back.legs[0].heading, 270, accuracy: 1)
    }

    func testOnewayGateFordPrivateAndMinimumMaintenanceAreNotUsed() throws {
        for (flags, surface) in [(RoadFlags.onewayBack, RoadSurface.paved), (.gate, .paved), (.ford, .paved), (.privateRoad, .paved),
                                 (.closed, .paved), (.seasonal, .paved), ([], .minmaint), ([], .trail)] {
            let g = Grid(size: 5, edit: { r in
                var r = r
                if r.a == (1, 0), r.b == (2, 0) { r.flags = flags; r.surface = surface }
                return r
            })
            let r = try g.router().route(from: Grid.p(0, 0), to: Grid.p(4, 0), depart: Grid.now)
            XCTAssertEqual(r.miles, 6, accuracy: 0.1, "\(flags) \(surface)")
        }
    }

    func testUncheckedDirtIsALastResort() throws {
        // Dirt straight there, or 2 miles farther on gravel.
        let g = Grid(size: 6, edit: { r in
            var r = r
            r.surface = r.a.1 == 0 && r.b.1 == 0 ? .dirt : .gravel
            return r
        })
        let unknown = try g.router().route(from: Grid.p(0, 1), to: Grid.p(5, -1), depart: Grid.now)
        XCTAssertNil(unknown.milesBySurface[.dirt])
        // Only dirt gets there: it's used, and said.
        let only = Grid(size: 6, edit: { r in
            var r = r
            if r.a.0 >= 3 { r.surface = .dirt }
            return r
        })
        let forced = try only.router().route(from: Grid.p(0, 0), to: Grid.p(5, 0), depart: Grid.now)
        XCTAssertTrue(forced.cautions.contains { $0.contains("mud after rain") }, "\(forced.cautions)")
        XCTAssertThrowsError(try only.router(rules: RoadRules(dirt: .never)).route(from: Grid.p(0, 0), to: Grid.p(5, 0), depart: Grid.now))
    }

    func testEveryRouteSaysWhatWasNotChecked() throws {
        let r = try Grid(size: 3).router().route(from: Grid.p(0, 0), to: Grid.p(2, 0), depart: Grid.now)
        XCTAssertEqual(r.notChecked.count, 4)
        XCTAssertTrue(r.notChecked.contains("Not checked: road closures."))
        var h = RoadHazards(checks: [.closures: .old(asOf: Grid.now.addingTimeInterval(-7200)), .mud: .current(asOf: Grid.now),
                                     .flooding: .partial(asOf: Grid.now, missing: "Iowa didn't load"), .winter: .current(asOf: Grid.now)])
        let s = try Grid(size: 3).router(hazards: h).route(from: Grid.p(0, 0), to: Grid.p(2, 0), depart: Grid.now)
        XCTAssertEqual(s.notChecked, ["Old information about road closures: 2 hr 0 min ago.",
                                      "Only part of the information about flooded roads: Iowa didn't load."])
        // The worse of two sources wins.
        h = h.merged(with: RoadHazards(checks: [.mud: .notChecked(why: "no signal")]))
        XCTAssertFalse(h.check(.mud).isCurrent)
    }

    func testClosureBlocksTheRoadButNotTheOnesCrossingIt() throws {
        let closed = RoadHazards.Item(id: "c", kind: .closures, effect: .blocks, title: "Closed: Road 0", lines: [[Grid.p(1, 0), Grid.p(4, 0)]])
        let router = Grid(size: 6).router(hazards: RoadHazards(items: [closed]))
        let net = router.network
        let blocked = (0..<net.edgeCount).filter { router.conditions.blocked(net, $0) != nil }
        XCTAssertEqual(blocked.count, 3)
        XCTAssertTrue(blocked.allSatisfy { net.name(edge: $0) == "Road 0" })
        XCTAssertEqual(try router.route(from: Grid.p(0, 0), to: Grid.p(5, 0), depart: Grid.now).miles, 7, accuracy: 0.1)
        // Straight across it.
        XCTAssertEqual(try router.route(from: Grid.p(2, 2), to: Grid.p(2, -2), depart: Grid.now).miles, 4, accuracy: 0.1)
    }

    func testAreasAndSpots() throws {
        let area = RoadHazards.Item(id: "a", kind: .flooding, effect: .slows(2), title: "Flood warning",
                                    areas: [GeoPolygon(outer: [Grid.p(-0.5, -0.5), Grid.p(1.5, -0.5), Grid.p(1.5, 0.5), Grid.p(-0.5, 0.5)])])
        let spot = RoadHazards.Item(id: "p", kind: .closures, effect: .blocks, title: "Washed out", point: Grid.p(3.5, 0.005))
        let router = Grid(size: 5).router(hazards: RoadHazards(items: [area, spot]))
        let r = try router.route(from: Grid.p(0, 0), to: Grid.p(4, 0), depart: Grid.now)
        XCTAssertEqual(r.miles, 6, accuracy: 0.1)
        XCTAssertTrue(r.cautions.contains("Flood warning"))
    }

    func testTwoStatesJoinAtTheLine() throws {
        // West and east halves in separate files, sharing the corners on x = 0.
        let line: (Int, Int) -> Bool = { x, _ in x == 0 }
        var west: [Grid.Road] = [], east: [Grid.Road] = []
        for x in -3..<0 { west.append(.init(a: (x, 0), b: (x + 1, 0), name: "West Road")) }
        for x in 0..<3 { east.append(.init(a: (x, 0), b: (x + 1, 0), name: "East Road")) }
        let a = Grid.graph(west, state: "AA", open: line), b = Grid.graph(east, state: "BB", open: line)
        let one = RoadNetwork([a])
        XCTAssertEqual(one.openEnd.filter { $0 }.count, 1)
        let net = RoadNetwork([a, b])
        XCTAssertEqual(net.nodeCount, 7)
        let r = try Router(network: net, now: Grid.now).route(from: Grid.p(-2.5, 0), to: Grid.p(2.5, 0), depart: Grid.now)
        XCTAssertEqual(r.miles, 5, accuracy: 0.05)
        XCTAssertEqual(r.legs.map(\.road), ["West Road", "East Road"])
    }

    func testNoRoadsHere() {
        XCTAssertThrowsError(try Grid(size: 3).router().locate(GeoPoint(lat: 35, lon: -90))) { XCTAssertEqual($0 as? Router.Failure, .noRoads) }
        XCTAssertThrowsError(try Router(network: RoadNetwork([]), now: Grid.now).locate(Grid.p(0, 0)))
    }

    func testPassagesAndTurnOffs() throws {
        let router = Grid(size: 8, extra: [.init(a: (3, 0), b: (103, 50), name: "Nowhere")]).router()
        let r = try router.route(from: Grid.p(0, 0), to: Grid.p(6, 0), depart: Grid.now)
        let p = r.passages { g, _ in Grid.xy(g).x > 2 && Grid.xy(g).x < 4 }
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0].seconds, 2.0 / 55 * 3600, accuracy: 25)
        XCTAssertFalse(p[0].endsInside)
        let turns = router.turnOffs(along: r)
        XCTAssertTrue(turns.contains { $0.road == "Avenue 2" && !$0.deadEnd })
    }

    func testDeadEnd() {
        let g = Grid(size: 3, extra: [.init(a: (0, 0), b: (9, 9), name: "Spur")], openEdge: false)
        let router = g.router(), net = router.network
        let spur = (0..<net.edgeCount).first { net.name(edge: $0) == "Spur" }!
        XCTAssertTrue(router.isDeadEnd(edge: spur, from: Int(net.edgeA[spur])))
        let normal = (0..<net.edgeCount).first { net.name(edge: $0) == "Road 0" }!
        XCTAssertFalse(router.isDeadEnd(edge: normal, from: Int(net.edgeA[normal])))
    }

    func testDamagedFileIsRefused() {
        XCTAssertThrowsError(try RoadGraph(file: Data("{\"format\": \"ultimate-chase-routing\", \"version\": 1, \"data\": \"AAAA\"}".utf8)))
        XCTAssertThrowsError(try RoadGraph(file: Data("{\"format\": \"other\", \"data\": \"AAAA\"}".utf8)))
        XCTAssertThrowsError(try RoadGraph(file: Data("{\"format\": \"ultimate-chase-routing\", \"version\": 9, \"data\": \"AAAA\"}".utf8))) {
            XCTAssertEqual($0 as? RoadGraph.ReadError, .newerVersion(9))
        }
    }
}
