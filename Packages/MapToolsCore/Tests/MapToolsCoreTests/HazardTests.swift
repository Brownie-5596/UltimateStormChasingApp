import XCTest
import StormRadioCore
import HazardsCore
@testable import MapToolsCore

/// A source that takes `seconds` and can't be stopped, like a download that ignores being cancelled.
private struct Stubborn: RoadHazardProviding {
    var seconds: Double
    var kinds: [RoadHazards.Kind] = RoadHazards.Kind.allCases
    func roadHazards(near point: GeoPoint, miles: Double, now: Date) async -> RoadHazards {
        await withCheckedContinuation { c in DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { c.resume() } }
        return RoadHazards(checks: Dictionary(uniqueKeysWithValues: kinds.map { ($0, .current(asOf: now)) }))
    }
}

final class HazardTimeoutTests: XCTestCase {
    /// How the app did it first: racing in a task group. The group waits for the slow source anyway.
    func testTaskGroupDoesNotTimeOut() async {
        let source = Stubborn(seconds: 1.5), start = Date()
        let h = await withTaskGroup(of: RoadHazards?.self) { g -> RoadHazards? in
            g.addTask { await source.roadHazards(near: Grid.p(0, 0), miles: 90, now: Grid.now) }
            g.addTask { try? await Task.sleep(nanoseconds: 100_000_000); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        XCTAssertNil(h)
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 1.4, "it gave up after 0.1 s but still waited for the source")
    }

    func testSlowSourceIsNotWaitedFor() async {
        let start = Date()
        let h = await RoadHazards.gather(from: [Stubborn(seconds: 0.01), Stubborn(seconds: 4)], near: Grid.p(0, 0), now: Grid.now, timeout: 0.5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.5)
        for k in RoadHazards.Kind.allCases { XCTAssertEqual(h.check(k), .notChecked(why: "it took too long")) }
    }

    func testSourcesRunTogether() async {
        let start = Date()
        let h = await RoadHazards.gather(from: [Stubborn(seconds: 0.6, kinds: [.mud]), Stubborn(seconds: 0.6, kinds: [.closures]), Stubborn(seconds: 0.6, kinds: [])],
                                         near: Grid.p(0, 0), now: Grid.now, timeout: 5)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.7)
        XCTAssertTrue(h.check(.mud).isCurrent && h.check(.closures).isCurrent)
        XCTAssertFalse(h.check(.winter).isCurrent)
    }
}

final class RoadKeyTests: XCTestCase {
    func testMapNames() {
        XCTAssertEqual(RoadKeys.highways(in: "I 29;US 81", state: "ND"), ["I29", "US81"])
        XCTAssertEqual(RoadKeys.highways(in: "Highway 133 (N-133)", state: "NE"), ["NE133"])
        XCTAssertEqual(RoadKeys.highways(in: "US-2/MN-220 (US 2 / MN 220)", state: "MN"), ["US2", "MN220"])
        XCTAssertEqual(RoadKeys.highways(in: "Spur 91B (S-91B)", state: "NE"), ["NE91B"])
        XCTAssertEqual(RoadKeys.highways(in: "State Highway 148", state: "IA"), ["IA148"])
        XCTAssertEqual(RoadKeys.highways(in: "K-7", state: "KS"), ["KS7"])
        // Its own road: closing US 61 doesn't close it.
        XCTAssertEqual(RoadKeys.highways(in: "US 61 Business", state: "IA"), ["US61 BUSINESS"])
        for street in ["4th Street", "South 4th Street", "County Road 12 (CR 12)", "N 27th Street", "State Street", "Road 33", "S 4th", "", "I Street"] {
            XCTAssertEqual(RoadKeys.highways(in: street, state: "NE"), [], street)
        }
    }

    /// The hazards module and the map have to name a road the same way.
    func testSameKeysAsTheHazardsModule() {
        for (name, s) in [("I-29", HazardState.nd), ("US 77", .ne), ("U.S. 2", .nd), ("NE 32", .ne), ("N-31", .ne), ("L-28B", .ne), ("KS 96", .ks), ("K-4", .ks),
                          ("SD-11", .sd), ("US-16A", .sd), ("Interstate 80", .ne), ("Nebraska Highway 77", .ne), ("MN 55", .mn), ("State Highway 5", .nd),
                          ("County Road 5", .mn), ("S 18th Street", .ne), ("Cedar Ave", .ia)] {
            XCTAssertEqual(RoadKeys.highways(in: name, state: s.rawValue).first, RoadText.routeKey(name, state: s), name)
        }
    }

    func testStreetNames() {
        XCTAssertEqual(RoadKeys.plain("W Dodge Rd"), RoadKeys.plain("West Dodge Road"))
        XCTAssertEqual(RoadKeys.plain("Co Rd 12"), RoadKeys.plain("CR 12"))
        XCTAssertNotEqual(RoadKeys.plain("County Road 12"), RoadKeys.plain("12th Road"))
    }
}

/// Pieces of what the states' feeds sent on December 22, 2026 (Fixtures/roads), on the real roads around those places
/// (OpenStreetMap, cut from the routing files).
final class StateRoadHazardTests: XCTestCase {
    static let now = Date(timeIntervalSince1970: 1_797_997_200)

    private struct Feed: HazardFetching {
        /// Part of the address → the answer. Anything else fails.
        var answers: [(String, Data)]
        var modified: Date?
        func fetch(_ url: URL, json body: Data?) async throws -> HazardReply {
            guard let a = answers.first(where: { url.absoluteString.contains($0.0) }) else { throw URLError(.badServerResponse) }
            return HazardReply(data: a.1, modified: modified)
        }
    }

    private func data(_ name: String) throws -> Data { try Fixtures.data("roads/\(name)") }
    private func net(_ s: String) throws -> RoadNetwork { RoadNetwork([try RoadGraph(file: data("routing-\(s).json"))]) }
    private static let nothing = Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)

    private func load(_ s: HazardState, edit: (String) -> String = { $0 }) async throws -> StateRoads {
        func d(_ n: String) throws -> Data { Data(edit(String(decoding: try data(n), as: UTF8.self)).utf8) }
        let answers: [(String, Data)]
        switch s {
        case .nd: answers = [("roads.json", try d("nd-roads.json")), ("travelalerts", Self.nothing), ("alerts", Self.nothing)]
        case .sd: answers = [("event_condition_lines", try d("sd-lines.json")), ("road-work", try d("sd-work.json")), ("icons.", Self.nothing), ("active_jurisdictions", Self.nothing)]
        case .mn: answers = [("map-features", try d("mn-events.json"))]
        case .ne, .ia, .ks: answers = [("graphql", try d("\(s.rawValue.lowercased()).json"))]
        }
        if s == .sd {
            // Its surface conditions aren't what's tested here.
            return StateRoads(state: s, reports: try SouthDakota.events(lines: answers[0].1, details: [answers[1].1]), checked: Self.now, sourceTime: Self.now)
        }
        return try await StateLoader(http: Feed(answers: answers, modified: Self.now)).load(s, now: Self.now)
    }

    private struct Blocked { var net: RoadNetwork; var c: RoadConditions; var edges: [Int] }

    private func blocked(_ roads: StateRoads, _ net: RoadNetwork) -> Blocked {
        let items = roads.reports.compactMap { StateRoadHazards.item($0, old: nil, now: Self.now) }
        let c = RoadConditions(network: net, hazards: RoadHazards(items: items), now: Self.now)
        return Blocked(net: net, c: c, edges: c.touched.filter { $0.value.blocked }.map { Int($0.key) })
    }

    private func pieces(_ net: RoadNetwork, _ key: String, near p: GeoPoint, miles: Double) -> [Int] {
        (0..<net.edgeCount).filter { e in net.highways(edge: e).contains(key) && net.line(edge: e).contains { Geo.distanceMiles($0, p) < miles } }
    }

    /// "Route impassable" on I-80 and I-880 in western Iowa: both sides of both, and nothing else.
    func testIowaInterstatesClosed() async throws {
        let b = blocked(try await load(.ia), try net("ia"))
        XCTAssertFalse(b.edges.isEmpty)
        for e in b.edges { XCTAssertFalse(Set(b.net.highways(edge: e)).isDisjoint(with: ["I80", "I880"]), "blocked \(b.net.name(edge: e))") }
        // I-80 and I-880 meet here; every piece of either within a mile is closed, in both directions.
        let junction = GeoPoint(lat: 41.47, lon: -95.62)
        let all = pieces(b.net, "I80", near: junction, miles: 3) + pieces(b.net, "I880", near: junction, miles: 3)
        XCTAssertFalse(all.isEmpty)
        let ways = all.map { b.net.flags(edge: $0) }
        XCTAssertTrue(ways.contains { !$0.isDisjoint(with: [.onewayForward, .onewayBack]) }, "divided")
        // (Iowa's lines leave out the half-mile curve inside the interchange.)
        for e in all where b.net.miles(edge: e) > 0.05 && !b.net.line(edge: e).allSatisfy({ (-95.5855 ... -95.5774).contains($0.lon) && $0.lat > 41.492 }) { XCTAssertTrue(b.edges.contains(e), "\(b.net.name(edge: e)) \(b.net.line(edge: e))") }
        // I-880 starts at I-29, which is open.
        let i29 = (0..<b.net.edgeCount).filter { b.net.highways(edge: $0).contains("I29") }
        XCTAssertFalse(i29.isEmpty)
        XCTAssertTrue(i29.allSatisfy { b.c.touched[Int32($0)]?.blocked != true })
        // One of them goes on past the piece of the map cut out here, and that's said.
        XCTAssertEqual(b.c.unplaced.map(\.id), ["511-ia-IASEG-3750108"])
    }

    /// Hillsboro to Buxton, North Dakota, with only the southbound side changed to "Closed".
    func testOnlyOneDirectionClosed() async throws {
        let roads = try await load(.nd) { text in
            var d = try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! [String: Any]
            d["features"] = (d["features"] as! [[String: Any]]).map { f in
                var f = f, p = f["properties"] as! [String: Any]
                if p["Direction"] as? String == "S" { p["CondDesc"] = "Closed"; p["ConditionCategory"] = "Red" }
                f["properties"] = p
                return f
            }
            return String(decoding: try! JSONSerialization.data(withJSONObject: d), as: UTF8.self)
        }
        XCTAssertEqual(roads.reports.filter { $0.kind == .closed }.map(\.direction), [180])
        let b = blocked(roads, try net("nd"))
        XCTAssertFalse(b.edges.isEmpty)
        var open = 0
        for e in pieces(b.net, "I29", near: GeoPoint(lat: 47.44, lon: -97.074), miles: 1.5) {
            let l = b.net.line(edge: e), f = b.net.flags(edge: e)
            var way = Geo.bearing(from: l[0], to: l[l.count - 1])
            if f.contains(.onewayBack) { way += 180 }
            let south = cos(way * .pi / 180) < 0
            XCTAssertEqual(b.edges.contains(e), south, "\(b.net.name(edge: e)) going \(Int(way))")
            if !south { open += 1 }
        }
        XCTAssertGreaterThan(open, 0)
        XCTAssertTrue(b.edges.allSatisfy { b.net.highways(edge: $0).contains("I29") })
    }

    func testHighwaysClosedInTheOtherStates() async throws {
        for (state, file, key, atLeast) in [(HazardState.mn, "mn", "US75", 0.25), (.sd, "sd", "SD11", 2.0), (.ne, "ne", "NE4", 5), (.ks, "ks", "KS3", 0.25)] {
            let b = blocked(try await load(state), try net(file))
            let mine = b.edges.filter { b.net.highways(edge: $0).contains(key) }
            XCTAssertGreaterThan(mine.reduce(0) { $0 + b.net.miles(edge: $1) }, atLeast, "\(state)")
            let others = b.edges.filter { !b.net.highways(edge: $0).contains(key) }.map { b.net.name(edge: $0) }
            switch state {
            // S 18th Street in Wisner, closed at US 275: the street, not the highway.
            case .ne: XCTAssertEqual(Set(others), ["18th Street South"])
            // KS 39 is closed at KS 3.
            case .ks: XCTAssertTrue(others.allSatisfy { $0.contains("KS 39") }, "\(others)")
            default: XCTAssertEqual(others, [], "\(state)")
            }
            XCTAssertTrue(b.c.unplaced.isEmpty, "\(state) \(b.c.unplaced)")
        }
    }

    // MARK: Trust

    private let fargo = GeoPoint(lat: 46.877, lon: -96.79)
    private func good(_ s: HazardState, age: TimeInterval = 0) -> StateRoads { StateRoads(state: s, reports: [], checked: Self.now.addingTimeInterval(-age), sourceTime: Self.now.addingTimeInterval(-age)) }

    func testOneUntrustedStateMakesItNotChecked() {
        let near = StateRoadHazards.states(near: fargo, miles: 90)
        XCTAssertTrue(near.contains(.nd) && near.contains(.mn))
        func check(_ change: (HazardStore) -> Void) -> RoadHazards.Check {
            let store = HazardStore()
            for s in near where s != .nd { store.set(good(s)) }
            change(store)
            return StateRoadHazards(store: store, winter: WinterStore(roads: store)).read(near: fargo, miles: 90, now: Self.now).check(.closures)
        }
        func isNotChecked(_ c: RoadHazards.Check, _ words: String) {
            guard case .notChecked(let why) = c else { return XCTFail("\(c)") }
            XCTAssertTrue(why?.contains(words) == true && why?.contains("North Dakota") == true, "\(why ?? "")")
        }
        XCTAssertTrue(check { $0.set(good(.nd)) }.isCurrent)
        isNotChecked(check { _ in }, "aren't loaded")
        isNotChecked(check { $0.fail(.nd, "no signal", at: Self.now) }, "aren't loaded")
        isNotChecked(check { $0.set(good(.nd, age: 45 * 60)) }, "45 min ago")
        isNotChecked(check { $0.set(StateRoads(state: .nd, reports: [], checked: Self.now, backup: true)) }, "backup")
        isNotChecked(check { $0.set(StateRoads(state: .nd, reports: [], checked: Self.now, missing: ["the no-travel areas"])) }, "the no-travel areas")
        isNotChecked(check { $0.set(StateRoads(state: .nd, reports: [], checked: Self.now, undrawn: ["No travel advised: X"])) }, "without a place")
        // Outside the six states nobody checks.
        XCTAssertFalse(StateRoadHazards(store: HazardStore()).read(near: GeoPoint(lat: 33, lon: -97), miles: 60, now: Self.now).check(.closures).isCurrent)
    }

    func testAnOldClosureStillBlocksAndSaysItsAge() {
        let closed = RoadReport(id: "x", state: .nd, kind: .closed, condition: .closed, route: "I-29", title: "I-29", lines: [[fargo, GeoPoint(lat: 47, lon: -96.8)]])
        func read(_ age: TimeInterval) -> RoadHazards {
            let store = HazardStore()
            store.set(StateRoads(state: .nd, reports: [closed], checked: Self.now.addingTimeInterval(-age)))
            return StateRoadHazards(store: store, winter: WinterStore(roads: store)).read(near: fargo, miles: 90, now: Self.now)
        }
        let h = read(2 * 3600)
        XCTAssertEqual(h.items.map(\.effect), [.blocks])
        XCTAssertEqual(h.items.first?.title, "Closed: I-29 (as of 2 hr 0 min ago)")
        XCTAssertFalse(h.check(.closures).isCurrent)
        XCTAssertTrue(read(13 * 3600).items.isEmpty, "too old to say anything")
        XCTAssertFalse(read(13 * 3600).check(.closures).isCurrent)
        // Mud and floods come from somewhere else.
        XCTAssertEqual(h.check(.mud), .notChecked(why: nil))
        XCTAssertEqual(h.check(.flooding), .notChecked(why: nil))
    }

    func testWhatEachReportDoes() {
        func item(_ k: RoadReportKind, _ c: RoadCondition = .unknown, ice: Bool = false, low: Bool = false, place: String? = nil, starts: Date? = nil) -> RoadHazards.Item? {
            StateRoadHazards.item(RoadReport(id: "x", state: .ne, kind: k, condition: c, ice: ice, lowVisibility: low, route: "I-80", direction: 270, title: "t", place: place,
                                             starts: starts, point: fargo), old: nil, now: Self.now)
        }
        XCTAssertEqual(item(.closed)?.effect, .blocks)
        XCTAssertEqual(item(.closed)?.road, .init(key: "I80", name: "I-80", direction: 270))
        XCTAssertEqual(item(.closed, place: "At Exit 401C ramp to I-180 SB")?.title, "Road or ramp closed: I-80, At Exit 401C ramp to I-180 SB")
        XCTAssertEqual(item(.closed, place: "At Exit 401C ramp to I-180 SB")?.effect, .slows(3))
        XCTAssertEqual(item(.closed, starts: Self.now.addingTimeInterval(86400))?.effect, .mention)
        XCTAssertEqual(item(.noTravel)?.effect, .slows(3))
        XCTAssertEqual(item(.crash)?.effect, .mention)
        XCTAssertEqual(item(.ramp)?.effect, .mention)
        XCTAssertNil(item(.condition, .normal))
        XCTAssertNil(item(.condition, .wet))
        XCTAssertEqual(item(.condition, .ice)?.kind, .winter)
        XCTAssertEqual(item(.condition, .covered, ice: true)?.effect, .slows(1.6))
        XCTAssertEqual(item(.condition, .normal, low: true)?.title, "Blowing snow or poor visibility: I-80")
    }

    func testBlackIce() {
        let store = HazardStore(), winter = WinterStore(roads: store), url = URL(string: "https://example.com")!
        for s in StateRoadHazards.states(near: fargo, miles: 90) { store.set(good(s)) }
        let source = StateRoadHazards(store: store, winter: winter)
        // December without station readings: the reports are current, the ice estimate is missing, and it's said.
        guard case .partial = source.read(near: fargo, miles: 90, now: Self.now).check(.winter) else { return XCTFail() }
        winter.setObs([RoadOb(id: "a", name: "Fargo", point: fargo, time: Self.now.addingTimeInterval(-600), surfaceF: 28, airF: 30, pavement: .wet, roadStation: true)], from: url)
        let h = source.read(near: fargo, miles: 90, now: Self.now)
        XCTAssertTrue(h.check(.winter).isCurrent)
        XCTAssertEqual(h.items.map(\.kind), [.winter])
        XCTAssertTrue(h.items[0].title.contains("likely") && h.items[0].title.contains("estimate"))
        XCTAssertEqual(h.items[0].effect, .slows(1.3))
    }

    // MARK: Matching, on the made-up grid

    private func grid(_ name: @escaping (Grid.Road) -> Grid.Road?) -> Grid { Grid(size: 6, edit: name) }

    func testStreetBesideAHighway() {
        // Road 0 is US 6; Main Street crosses it at x = 2.
        let g = grid { r in
            var r = r
            if r.name == "Road 0" { r.name = "Dodge Road (US 6)" }
            if r.name == "Avenue 2" { r.name = "Main Street" }
            return r
        }
        let net = RoadNetwork([g.graph()])
        func found(_ i: RoadHazards.Item) -> (Set<String>, Bool) {
            let f = RoadConditions.roads(of: i, in: net)
            return (Set(f.edges.map { net.name(edge: $0) }), f.complete)
        }
        func item(_ road: RoadHazards.Road, _ p: GeoPoint? = nil, line: [GeoPoint] = []) -> RoadHazards.Item {
            RoadHazards.Item(id: "c", kind: .closures, effect: .blocks, title: "Closed", lines: line.isEmpty ? [] : [line], point: p, road: road)
        }
        // The spot is on the highway, the report is about the street, and the other way around.
        XCTAssertEqual(found(item(.init(name: "Main St"), Grid.p(2, 0))).0, ["Main Street"])
        XCTAssertEqual(found(item(.init(key: "US6", name: "US 6"), Grid.p(2, 0.05))).0, ["Dodge Road (US 6)"])
        XCTAssertEqual(found(item(.init(key: "US6", name: "US 6"), line: [Grid.p(-2, 0.05), Grid.p(3, 0.05)])).0, ["Dodge Road (US 6)"])
        // A street this map doesn't know, right on the highway's edge but across it: nothing closed, and it's said.
        let lost = found(item(.init(name: "Oak St"), line: [Grid.p(3.5, -0.4), Grid.p(3.5, 0.4)]))
        XCTAssertTrue(lost.0.isEmpty)
        XCTAssertFalse(lost.1)
        // A highway the map names differently is still closed.
        XCTAssertEqual(found(item(.init(key: "NE92", name: "NE 92"), line: [Grid.p(-2, 3.02), Grid.p(3, 3.02)])).0, ["Road 3"])
        // Nowhere near a road with that number: said with every route.
        let c = RoadConditions(network: net, hazards: RoadHazards(items: [item(.init(key: "US275", name: "US 275"), Grid.p(1, 1))]), now: Grid.now)
        XCTAssertEqual(c.unplaced.count, 1)
        XCTAssertTrue(c.touched.isEmpty)
        XCTAssertTrue(c.gaps.contains { $0.contains("found on this app's roads, so a route may use it") })
    }

    // MARK: Public parts other modules use

    func testJunctions() throws {
        let net = RoadNetwork([Grid(size: 2).graph()])
        let n = try XCTUnwrap(net.nearestNode(to: Grid.p(0.02, 0.02)))
        let exits = net.exits(node: n)
        XCTAssertEqual(exits.map { Int(($0.heading / 90).rounded()) % 4 }.sorted(), [0, 1, 2, 3])
        for x in exits {
            XCTAssertTrue(x.allowed)
            XCTAssertEqual(net.node(across: x.edge, from: n), x.to)
            XCTAssertEqual(x.forward ? net.ends(edge: x.edge).a : net.ends(edge: x.edge).b, n)
        }
        XCTAssertNil(net.nearestNode(to: Grid.p(0.5, 0.5), meters: 100))
    }
}
