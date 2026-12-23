import XCTest
import ChaseKit
import StormRadioCore
import MapCore
@testable import HazardsCore

final class PlowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_050_000)

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func at(_ lat: Double, _ lon: Double, _ minutesAgo: Double) -> PlowFix { PlowFix(at: now.addingTimeInterval(-minutesAgo * 60), point: GeoPoint(lat: lat, lon: lon)) }

    private func road(_ route: String, _ line: [(Double, Double)], state: HazardState = .ia) -> RoadReport {
        RoadReport(id: route + "\(line[0])", state: state, kind: .condition, condition: .covered, route: route, title: route, lines: [line.map { GeoPoint(lat: $0.0, lon: $0.1) }])
    }

    // MARK: Feeds

    func testEveryStatesPlows() throws {
        for (s, f) in [(HazardState.nd, "nd_plows.json"), (.mn, "mn_plows.json"), (.ia, "ia_plows.json"), (.ne, "ne_plows.json"), (.ks, "ks_plows.json")] {
            let list = try PlowFeeds.parse(fixture(f), state: s)
            XCTAssertGreaterThanOrEqual(list.count, 2, f)
            for p in list {
                let b = s.box, last = try XCTUnwrap(p.last)
                XCTAssertTrue((b.south - 0.2...b.north + 0.2).contains(last.point.lat) && (b.west - 0.2...b.east + 0.2).contains(last.point.lon), "\(f) \(last.point)")
                // All were downloaded within an hour of each other: a wrong time zone would be 6 hours off.
                XCTAssertLessThan(abs(last.at.timeIntervalSince(now)), 2 * 3600, "\(f) \(last.at)")
                XCTAssertEqual(p.fixes, p.fixes.sorted { $0.at < $1.at })
            }
        }
        XCTAssertNotNil(try PlowFeeds.parse(fixture("nd_plows.json"), state: .nd).first?.pictures.first)
        XCTAssertNotNil(try PlowFeeds.parse(fixture("mn_plows.json"), state: .mn).first?.route)
        XCTAssertTrue(try PlowFeeds.parse(fixture("ks_plows.json"), state: .ks).contains { !$0.pictures.isEmpty && $0.route != nil })
        XCTAssertThrowsError(try PlowFeeds.parse(Data(#"{"error":{"code":400}}"#.utf8), state: .ia))
        XCTAssertThrowsError(try PlowFeeds.parse(Data("[]".utf8), state: .mn))
    }

    func testIowaPicturesJoinTheirTruck() throws {
        let store = PlowStore()
        let trucks = try PlowFeeds.parse(fixture("ia_plows.json"), state: .ia), pictures = try PlowFeeds.parse(fixture("ia_plow_pictures.json"), state: .ia)
        XCTAssertEqual(Set(trucks.map(\.id)), Set(pictures.map(\.id)))
        let latest = try XCTUnwrap((trucks + pictures).compactMap(\.last?.at).max())
        store.add(pictures + trucks, state: .ia, roads: nil, now: latest)
        let p = try XCTUnwrap(store.plow(trucks[0].id))
        XCTAssertGreaterThan(p.fixes.count, 1)
        XCTAssertFalse(p.pictures.isEmpty)
        XCTAssertFalse(p.route?.hasSuffix(" W") ?? false)
    }

    // MARK: Which road

    func testPassOnTheRoadItDrove() {
        let roads = PlowRoads(reports: [road("US 20", [(42.5, -95.0), (42.5, -94.6)]),
                                        road("IA 4", [(42.3, -94.8), (42.7, -94.8)]),      // crosses it
                                        road("IA 7", [(42.53, -95.0), (42.53, -94.6)])])   // 2 miles north, same way
        XCTAssertTrue(roads.pieces.allSatisfy { (0.5...1.6).contains(zip($0.line, $0.line.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }) })
        let hits = roads.passes(at(42.5, -94.9, 20), at(42.5, -94.7, 8), state: .ia, route: nil)
        XCTAssertFalse(hits.isEmpty)
        XCTAssertTrue(hits.allSatisfy { roads.pieces[$0.piece].route == "US 20" && $0.way == "E" })
        XCTAssertTrue(hits.allSatisfy { (-94.93 ... -94.67).contains(roads.pieces[$0.piece].middle.lon) }, "only between its two positions")
        XCTAssertEqual(hits.map(\.at), hits.map(\.at).sorted())
    }

    func testNothingWhenItIsNotClear() {
        let roads = PlowRoads(reports: [road("US 20", [(42.5, -95.0), (42.5, -94.6)]), road("IA 4", [(42.5005, -95.0), (42.5005, -94.6)])])
        let a = at(42.5, -94.9, 20), b = at(42.5, -94.8, 10)
        XCTAssertTrue(roads.passes(a, b, state: .ia, route: nil).isEmpty, "two roads on the same spot")
        XCTAssertTrue(roads.passes(a, b, state: .ia, route: "I-80").isEmpty)
        XCTAssertTrue(roads.passes(a, b, state: .ia, route: "US 20").allSatisfy { roads.pieces[$0.piece].route == "US 20" })
        XCTAssertFalse(roads.passes(a, b, state: .ia, route: "US 20").isEmpty)
        XCTAssertTrue(roads.passes(at(42.5, -94.9, 40), b, state: .ia, route: "US 20").isEmpty, "30 minutes apart")
        XCTAssertTrue(roads.passes(b, at(42.5, -94.8005, 5), state: .ia, route: "US 20").isEmpty, "parked")
        XCTAssertTrue(roads.passes(a, at(42.5, -94.7, 19), state: .ia, route: "US 20").isEmpty, "10 miles in a minute")
        XCTAssertTrue(roads.passes(at(42.45, -94.9, 20), at(42.45, -94.8, 10), state: .ia, route: "US 20").isEmpty, "a county road 3 miles south")
        XCTAssertTrue(roads.passes(a, b, state: .ne, route: "US 20").isEmpty, "another state")
        XCTAssertTrue(roads.passes(at(42.5, -94.9, 24), at(42.5, -94.87, 10), state: .ia, route: "US 20").isEmpty, "1.5 miles in 14 minutes")
        let one = PlowRoads(reports: [road("US 20", [(42.5, -95.0), (42.5, -94.6)])])
        XCTAssertFalse(one.passes(a, b, state: .ia, route: nil).isEmpty)
        XCTAssertTrue(one.passes(a, b, state: .ia, route: "Main St").isEmpty, "the state says it's on a street")
        XCTAssertTrue(one.passes(a, b, state: .ia, route: "IA 4").isEmpty, "the state says another road")
    }

    // MARK: What's kept

    private func checked(_ r: [RoadReport]) -> StateRoads { StateRoads(state: .ia, reports: r, checked: now) }

    func testLatestPassPerDirectionAndMemory() throws {
        let store = PlowStore(), report = checked([road("US 20", [(42.5, -95.0), (42.5, -94.6)])])
        store.add([Plow(id: "ia-1", state: .ia, route: "US 20", fixes: [at(42.5, -94.9, 50), at(42.5, -94.7, 38)])], state: .ia, roads: report, now: now)
        store.add([Plow(id: "ia-2", state: .ia, route: "US 20", fixes: [at(42.5, -94.7, 20), at(42.5, -94.9, 8)])], state: .ia, roads: report, now: now)
        let mid = try XCTUnwrap(store.pieces(now: now).first { abs($0.middle.lon + 94.8) < 0.02 })
        XCTAssertEqual(Set(mid.passes.keys), ["E", "W"])
        XCTAssertEqual(now.timeIntervalSince(mid.passes["W"]!) / 60, 14, accuracy: 2)
        XCTAssertEqual(mid.latest, mid.passes["W"])

        let again = PlowStore()
        again.restore(try JSONDecoder.chaseKit.decode(PlowStore.Saved.self, from: JSONEncoder.chaseKit.encode(store.saved)), now: now)
        XCTAssertEqual(again.pieces(now: now).count, store.pieces(now: now).count)
        XCTAssertTrue(again.pieces(now: now.addingTimeInterval(25 * 3600)).isEmpty, "a day old")
        XCTAssertNil(again.watched("IA"), "it wasn't watching while closed")
    }

    func testTheSamePositionsTwiceAndAClockAhead() {
        let store = PlowStore(), report = checked([road("US 20", [(42.5, -95.0), (42.5, -94.6)])])
        let p = Plow(id: "ia-1", state: .ia, route: "US 20", fixes: [at(42.5, -94.9, 50), at(42.5, -94.8, 44)])
        store.add([p], state: .ia, roads: report, now: now)
        let first = store.pieces(now: now)
        store.add([p], state: .ia, roads: report, now: now)
        XCTAssertEqual(store.pieces(now: now), first)
        store.add([Plow(id: "ia-9", state: .ia, route: "US 20", fixes: [at(42.5, -94.8, -300), at(42.5, -94.7, -306)])], state: .ia, roads: report, now: now)
        XCTAssertEqual(store.pieces(now: now), first)
    }

    /// The PC cuts roads a little differently: its westbound pass must not show as "no plow seen" on the app's piece.
    func testCardLooksAtThePiecesBesideIt() throws {
        let store = PlowStore()
        store.add([Plow(id: "ia-1", state: .ia, route: "US 20", fixes: [at(42.5, -94.9, 30), at(42.5, -94.7, 18)])], state: .ia, roads: checked([road("US 20", [(42.5, -95.0), (42.5, -94.6)])]), now: now)
        let mine = try XCTUnwrap(store.pieces(now: now).first)
        let line = mine.line.map { GeoPoint(lat: $0.lat + 0.003, lon: $0.lon + 0.002) }
        store.set(pc: .init(pieces: [PlowedPiece(state: "IA", route: "US 20", line: line, passes: ["W": now.addingTimeInterval(-600)])], since: [:], gaps: [:], at: now, problems: [:]))
        XCTAssertEqual(Set(try XCTUnwrap(store.piece(mine.key, now: now)).passes.keys), ["E", "W"])
    }

    func testFromYourPC() throws {
        let json = #"{"generatedAt":"2026-12-23T18:00:00Z","recordingSince":{"IA":"2026-12-23T03:00:00Z"},"gaps":{"IA":[["2026-12-23T05:00:00Z","2026-12-23T06:00:00Z"],["bad"]]},"states":{"IA":{"okAt":null,"error":"No answer","trucks":0}},"# +
            #""pieces":[{"s":"IA","r":"US 20","l":[[-95.0,42.5],[-94.99,42.5],[-94.98,42.5]],"p":{"E":1798040000}},{"s":"IA","r":"US 20","l":[],"p":{"E":1}}]}"#
        let store = PlowStore(), pc = try PlowStore.parsePC(Data(json.utf8), now: now)
        XCTAssertEqual(pc.problems, ["IA": "No answer"])
        store.set(pc: pc)
        XCTAssertEqual(store.pieces(now: now).count, 1)
        XCTAssertEqual(store.watched("IA")?.byPC, true)
        XCTAssertEqual(store.gap("IA", now: now)?.duration, 3600)
        XCTAssertThrowsError(try PlowStore.parsePC(Data("{}".utf8), now: now))
    }

    // MARK: Cards

    func testCardsSayWhatIsNotKnown() throws {
        let store = PlowStore(), t = Date()
        func fix(_ lon: Double, _ m: Double) -> PlowFix { PlowFix(at: t.addingTimeInterval(-m * 60), point: GeoPoint(lat: 42.5, lon: lon), picture: URL(string: "https://example.com/\(m).jpg")) }
        store.add([Plow(id: "ia-1", state: .ia, route: "US 20", heading: "East", fixes: [fix(-94.9, 20), fix(-94.7, 9)])], state: .ia,
                  roads: StateRoads(state: .ia, reports: [road("US 20", [(42.5, -95.0), (42.5, -94.6)])], checked: t), now: t)
        let feature = { (id: String) in MapFeature(properties: ["id": .string(id)], tap: GeoPoint(lat: 42.5, lon: -94.8), styleLayerID: "x") }
        let truck = try XCTUnwrap(PlowsLayer(store: store).card(for: feature("ia-1")))
        XCTAssertEqual(truck.title, "Plow on US 20")
        XCTAssertEqual(truck.pictures.map(\.url.lastPathComponent), ["9.0.jpg", "20.0.jpg"], "newest first")
        let piece = try XCTUnwrap(store.pieces(now: t).last)
        let card = try XCTUnwrap(PlowedLayer(store: store).card(for: feature(piece.key)))
        XCTAssertTrue(card.text!.contains("blade may have been up"))
        XCTAssertTrue(card.rows.contains { $0.label == "Westbound" && $0.value == "No plow seen" })
        XCTAssertTrue(card.rows.contains { $0.label == "App watched since" })
    }

    /// Set LIVE_PLOWS=1 to try the real feeds.
    func testLive() async throws {
        guard ProcessInfo.processInfo.environment["LIVE_PLOWS"] != nil else { throw XCTSkip("live") }
        let http = HazardFetcher(), store = PlowStore(), loader = StateLoader(http: http)
        for s in PlowFeeds.states {
            let t0 = Date()
            let roads = try? await loader.load(s, now: t0)
            let t1 = Date()
            var list: [Plow] = [], bytes = 0
            for r in PlowFeeds.requests(s, near: GeoPoint(lat: 41.6, lon: -93.6)) { let d = try await http.fetch(r.url, json: r.body).data; bytes += d.count; list += try PlowFeeds.parse(d, state: s) }
            let t2 = Date()
            store.add(list, state: s, roads: roads, now: Date())
            let trucks = store.current(now: Date()).filter { $0.state == s }
            print("LIVE \(s.rawValue) trucks \(trucks.count) with route \(trucks.filter { $0.route != nil }.count) pictures \(trucks.filter { !$0.pictures.isEmpty }.count) pieces of road \(store.roads(s, from: roads)?.pieces.count ?? 0)",
                  "passes \(store.pieces(now: Date()).filter { $0.state == s.rawValue }.count) KB \(bytes / 1000) secs roads \(t1.timeIntervalSince(t0)) plows \(t2.timeIntervalSince(t1)) match \(Date().timeIntervalSince(t2))")
        }
        print("LIVE map KB", store.plowedGeoJSON(now: Date()).count / 1000, store.plowGeoJSON(now: Date()).count / 1000)
        for p in store.pieces(now: Date()).shuffled().prefix(12) { print("LIVE", p.state, p.route, p.middle.lat, p.middle.lon, p.passes.map { "\($0.key) \(Int(Date().timeIntervalSince($0.value) / 60))m" }) }
    }
}
