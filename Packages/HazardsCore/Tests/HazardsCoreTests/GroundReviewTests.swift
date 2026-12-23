import XCTest
import StormRadioCore
import MapCore
import RoadsCore
@testable import HazardsCore

/// The findings of the lane 2A review. Every one of these failed on the code before it (6316be5), so they only use what
/// that code had too.
final class GroundReviewTests: XCTestCase {
    let here = GeoPoint(lat: 47.2, lon: -97.2)
    let june = Date(timeIntervalSince1970: 1_781_600_000)
    let november = Date(timeIntervalSince1970: 1_794_312_000)
    let december = Date(timeIntervalSince1970: 1_798_000_000)
    let april = Date(timeIntervalSince1970: 1_775_577_600)
    let gumbo = Soil(clay: 3, drainage: 2)

    func rain(_ h1: Float, _ h24: Float, _ h48: Float, _ h72: Float, at: Date) -> RainGrid {
        let b = GridBox(around: here, lonDegrees: 3, latDegrees: 2.4, step: 0.03), n = b.cols * b.rows
        return RainGrid(box: b, validAt: at, inches: [1: .init(repeating: h1, count: n), 24: .init(repeating: h24, count: n), 48: .init(repeating: h48, count: n), 72: .init(repeating: h72, count: n)])
    }
    func file() throws -> GroundFile { try GroundFile(data: Data(contentsOf: XCTUnwrap(Bundle.module.url(forResource: "Fixtures/hazards-test-ahead.json", withExtension: nil)))) }
    func store(obs: [RoadOb] = [], roads: SurfaceIndex? = nil) throws -> GroundStore {
        let g = GroundStore(settings: { .defaults }, obs: { obs }, surfaces: { _ in roads })
        g.setFiles([try file()])
        return g
    }
    func north(_ miles: Double) -> GeoPoint { Geo.destination(from: here, bearingDegrees: 0, miles: miles) }
    func model(_ at: Date, _ surface: Double, _ below: Double) -> GroundPoint { GroundPoint(point: here, time: at, surfaceF: surface, belowF: below, snowDepthInches: 0, melted: 0, rainShare: 1) }

    // 1. The second ford is spoken too, also after a busy radio.
    func testTwoFordsInARowBothTalk() throws {
        for busy in [0.0, 100] {
            let g = try store()
            g.rain = rain(3, 4, 4, 4, at: june)
            g.marks = [HazardMark(kind: .flooded, point: north(3), at: june)]
            var gate = DrivingAlertGate(), said: [Double] = []
            for s in stride(from: 0.0, to: 400, by: 2) {
                let now = june.addingTimeInterval(s), at = -1.6 + s * 45 / 3600
                let a = g.waterAlerts(AheadContext(position: north(at), heading: 0, speedMPH: 45), now: now, layerID: "w")
                if gate.next(a, now: now, mayTalk: s >= busy).say != nil { said.append(at) }
            }
            XCTAssertEqual(said.count, 2, "radio busy for the first \(busy) s: \(said)")
        }
    }

    // 2. Cold, and rain or snow not known: a banner below every winter alert.
    func testAFordInUnknownSnowNeverGoesBeforeWinterAlerts() throws {
        for f in [28.0, 32, 36] {
            let g = try store(obs: [RoadOb(id: "a", name: "Hillsboro", point: here, time: december, airF: f)])
            g.rain = rain(0.05, 0.6, 0.6, 0.6, at: december)
            let a = g.waterAlerts(AheadContext(position: north(-0.4), heading: 0, speedMPH: 45), now: december, layerID: "w")
            XCTAssertFalse(a.contains { $0.speak }, "\(f)")
            XCTAssertTrue(a.allSatisfy { $0.priority <= 1 }, "\(f)")
            let ice = DrivingAlert(id: "ice", title: "Ice", spoken: "", miles: 5, systemImage: "", priority: 2)
            var gate = DrivingAlertGate()
            let first = gate.next(a + [ice], now: december, mayTalk: true)
            XCTAssertEqual(first.show?.id, "ice")
            XCTAssertEqual(first.say?.id, "ice")
        }
    }

    // 3. The strongest echoes.
    func testPinkAndWhiteRadarIsHeavyRainAndUnknownColorsAreNotNone() {
        for (v, c) in [(55.0, (177, 0, 0)), (55.5, (185, 26, 26)), (56, (193, 51, 51)), (56.5, (200, 77, 77)), (57, (208, 102, 102)), (58, (224, 153, 153)), (59, (239, 204, 204)), (59.5, (247, 230, 230)),
                       (60, (255, 255, 255)), (61, (255, 227, 255)), (62, (255, 200, 255))] {
            XCTAssertEqual(Double(RadarColors.dbz(red: c.0, green: c.1, blue: c.2)), v, accuracy: 0.3, "\(v)")
        }
        for c in [(0, 0, 255), (128, 128, 128), (0, 255, 255), (120, 60, 20)] { XCTAssertNotEqual(RadarColors.dbz(red: c.0, green: c.1, blue: c.2), 0, "\(c): not known isn't none") }
        // From the real scale below 40 dBZ.
        for c in [(142, 131, 124), (146, 137, 106), (188, 188, 146), (210, 212, 180), (170, 177, 180), (148, 155, 181), (124, 137, 175), (67, 94, 159), (81, 134, 183), (93, 177, 203), (82, 214, 162), (48, 214, 91),
                  (12, 159, 17), (9, 98, 10), (83, 134, 6), (157, 173, 4), (230, 213, 1)] { XCTAssertEqual(RadarColors.dbz(red: c.0, green: c.1, blue: c.2), 0, "\(c)") }
    }

    // 4. Frozen only when it's frozen at 2 inches too, now, and never against your own mark.
    func testAThinCrustIsNotFrozenGround() {
        let r = rain(0, 2, 2, 2, at: november)
        func call(_ s: Double, _ b: Double, age: Double = 0, air: Double? = nil, mark: Double? = nil) -> MudCall {
            let obs = air.map { [RoadOb(id: "a", name: "Hillsboro", point: here, time: november, airF: $0)] } ?? []
            let g = GroundInfo.at(here, model: [model(november.addingTimeInterval(-age * 3600), s, b)], obs: obs, now: november)
            return Mud.assess(surface: .dirt, soil: gumbo, rain: r, at: here, ground: g, muddyMark: mark, now: november)
        }
        for (s, b) in [(31.0, 42.0), (32, 45), (30, 38)] {
            XCTAssertFalse(call(s, b).frozen, "\(s) over \(b)")
            XCTAssertEqual(call(s, b).level, .likely)
            XCTAssertTrue(call(s, b).unsure)
        }
        XCTAssertTrue(call(28, 30).frozen)
        XCTAssertFalse(call(28, 30, age: 5).frozen, "an old reading")
        XCTAssertFalse(call(28, 30, air: 50).frozen, "50 degrees at the station")
        XCTAssertTrue(call(28, 30, air: 30).frozen)
        XCTAssertEqual(call(28, 30, mark: 5).level, .likely, "you were there")
        XCTAssertEqual(call(31, 42, mark: 5).level, .likely)
    }

    // 5. Mud doesn't end after 72 hours, and a thaw needs no rain.
    func testMudAfterThreeDaysAndInSpring() {
        for now in [november, june] {
            let c = Mud.assess(surface: .dirt, soil: gumbo, rain: rain(0, 0, 0, 0, at: now), at: here, ground: GroundInfo(state: .soft, rainShare: 1, why: ""), now: now)
            XCTAssertFalse(c.isClear, "the days before aren't known")
        }
        let thaw = GroundInfo.at(here, model: [model(april, 48, 38)], obs: [], now: april)
        XCTAssertFalse(Mud.assess(surface: .dirt, soil: gumbo, rain: rain(0, 0, 0, 0, at: april), at: here, ground: thaw, now: april).isClear)
    }

    // 6. A state without the download is named.
    func testAMissingStateIsNamed() throws {
        let iowa = GeoPoint(lat: 41.9, lon: -95.0)
        let g = try store()
        let b = GridBox(around: iowa, lonDegrees: 3, latDegrees: 2.4, step: 0.03), n = b.cols * b.rows
        g.rain = RainGrid(box: b, validAt: june, inches: [1: .init(repeating: 2, count: n), 24: .init(repeating: 5, count: n), 48: .init(repeating: 5, count: n), 72: .init(repeating: 5, count: n)])
        g.gauges = .init([], at: june)
        g.rising = .init([], at: june)
        for layer in [HazardsInfo.mud, HazardsInfo.water] { XCTAssertTrue(g.problemText(you: iowa, layers: [layer], now: june)?.contains("Iowa") ?? false, layer) }
    }

    // Smaller ones.

    func testADeerBannerWaitsForTheClosureBanner() {
        var gate = DrivingAlertGate(), shown: [String: Double] = [:]
        let c = DrivingAlert(id: "closed", title: "", spoken: "", miles: 3, systemImage: "", priority: 3), d = DrivingAlert(id: "deer", title: "", spoken: "", miles: 0, systemImage: "", priority: 0)
        for s in stride(from: 0.0, through: 20, by: 1) { if let x = gate.next([c, d], now: june.addingTimeInterval(s), mayTalk: false).show { shown[x.id] = s } }
        XCTAssertEqual(shown["closed"], 0)
        XCTAssertGreaterThanOrEqual(shown["deer"] ?? 0, 15)
    }

    func testIceOrDistanceAtAGaugeIsNotLikelyFlooding() {
        func call(_ miles: Double, _ now: Date, _ ground: GroundInfo) -> WaterCall {
            let x = RiverGauge(id: "g", river: "R", place: "", point: Geo.destination(from: here, bearingDegrees: 90, miles: miles), stage: .minor, time: now, observed: "")
            return WaterCall.assess(LowCrossing(point: here, ford: true), rain: rain(0, 0, 0, 0, at: now), ground: ground, gauges: [x], rising: [], now: now)
        }
        XCTAssertNotEqual(call(1, december, GroundInfo(state: .frozen, rainShare: 0, why: "")).level, .likely)
        XCTAssertNotEqual(call(7, june, GroundInfo(state: .soft, rainShare: 1, why: "")).level, .likely)
        XCTAssertEqual(call(1, june, GroundInfo(state: .soft, rainShare: 1, why: "")).level, .likely)
    }

    func testFloodDataFromFarAwayDoesNotCount() throws {
        let g = try store()
        g.rain = rain(0, 0, 0, 0, at: june)
        g.gauges = .init([], at: june.addingTimeInterval(-2.9 * 3600))
        g.rising = .init([], at: june.addingTimeInterval(-2.9 * 3600))
        XCTAssertTrue(g.problemText(you: here, layers: [HazardsInfo.water], now: june)?.contains("flood data") ?? false, "nobody knows where that was for")
    }

    /// The second review's drive: real roads to mapped fords in five states after 3 inches of rain, one position every 2
    /// seconds. Roads without a mapped surface and bends just before the water went silent. Plus roads that only point at a ford.
    func testDrivingAtRealFords() throws {
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: fixture("ford-drives.json")) as? [String: Any])
        func part(_ k: String) throws -> Data { try JSONSerialization.data(withJSONObject: XCTUnwrap(o[k])) }
        let file = try GroundFile(data: part("hazards")), index = try SurfaceIndex(data: part("surface"))
        var count: [String: (all: Int, warned: Int)] = [:], silent: [GeoPoint] = []
        for d in try XCTUnwrap(o["drives"] as? [[String: Any]]) {
            let ford = GeoPoint(lat: try XCTUnwrap(d["lat"] as? Double), lon: try XCTUnwrap(d["lon"] as? Double)), kind = try XCTUnwrap(d["kind"] as? String)
            let g = GroundStore(settings: { .defaults }, obs: { [] }, surfaces: { _ in index }, routes: { _ in [] })
            g.setFiles([file])
            let box = GridBox(around: ford, lonDegrees: 1, latDegrees: 1, step: 0.05), n = box.cols * box.rows
            g.rain = RainGrid(box: box, validAt: june, inches: [1: .init(repeating: 0.5, count: n), 24: .init(repeating: 3, count: n), 48: .init(repeating: 3, count: n), 72: .init(repeating: 3, count: n)])
            g.setGauges([], at: june, area: .init(ford, miles: 120))
            g.setRising([], at: june, area: .init(ford, miles: 45))
            let key = try XCTUnwrap(file.crossings.min { Geo.distanceMiles($0.point, ford) < Geo.distanceMiles($1.point, ford) }).key
            let pts = try XCTUnwrap(d["pts"] as? [[NSNumber]]).map { $0.map(\.doubleValue) }
            let first = pts.firstIndex { p in
                g.waterAlerts(AheadContext(position: GeoPoint(lat: p[0], lon: p[1]), heading: p[2], speedMPH: p[3]), now: june, layerID: "w").contains { $0.speak && $0.id.contains(key) }
            }
            // At least 8 seconds before the water.
            let warned = kind == "approach" ? first.map { (pts.count - $0) * 2 >= 8 } ?? false : first != nil
            count[kind, default: (0, 0)].all += 1
            if warned { count[kind]!.warned += 1 } else if kind == "approach" { silent.append(ford) }
        }
        print("ford drives", count, "silent", silent)
        let approach = try XCTUnwrap(count["approach"]), pass = try XCTUnwrap(count["pass"]), side = try XCTUnwrap(count["side"])
        XCTAssertGreaterThan(approach.all, 70)
        // One is a farm track with a hairpin right at the water.
        XCTAssertLessThanOrEqual(silent.count, 1, "\(silent)")
        XCTAssertLessThanOrEqual(Double(pass.warned) / Double(pass.all), 0.15, "roads that only point at a ford")
        XCTAssertLessThanOrEqual(Double(side.warned) / Double(side.all), 0.5, "fords just off your road")
    }
}
