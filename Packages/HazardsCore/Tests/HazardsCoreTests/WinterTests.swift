import XCTest
import StormRadioCore
import MapCore
import LocalCore
@testable import HazardsCore

final class WinterTests: XCTestCase {
    let now = sampleTime
    let home = GeoPoint(lat: 47.5, lon: -98.0)
    func ob(_ id: String = "a", at p: GeoPoint? = nil, surface: Double? = nil, air: Double? = nil, dew: Double? = nil, vis: Double? = nil, precip: Double? = nil,
            pavement: RoadOb.Pavement? = nil, codes: [String] = [], age: TimeInterval = 600) -> RoadOb {
        RoadOb(id: id, name: "Station", point: p ?? home, time: now.addingTimeInterval(-age), surfaceF: surface, airF: air, dewF: dew, visibilityMiles: vis,
               precipHour: precip, pavement: pavement, codes: codes)
    }
    func risk(_ o: RoadOb) -> IceRisk { BlackIce.assess(o).risk }

    func testStations() throws {
        let nd = try StationFeeds.northDakota(fixture("nd_ess.json"))
        let salem = try XCTUnwrap(nd.first { $0.name.hasPrefix("New Salem") })
        XCTAssertEqual(salem.surfaceF, 13.5)
        XCTAssertEqual(salem.pavement, .dry)
        XCTAssertEqual(salem.time, WxDate.iso("2026-12-23T01:05:24Z"), "UTC, though the file doesn't say so")
        let mn = try StationFeeds.minnesota(fixture("mn_rwis.json"))
        let dil = try XCTUnwrap(mn.first { $0.name.hasPrefix("Dilworth") })
        XCTAssertEqual(dil.surfaceF, 27)
        XCTAssertEqual(dil.dewF, 9)
        XCTAssertEqual(dil.visibilityMiles, 12)
        XCTAssertEqual(risk(dil), .none, "cold but dry")
        let ap = try StationFeeds.iem(fixture("iem_ND_ASOS.json"))
        XCTAssertEqual(ap.first { $0.id == "iem-HZE" }?.visibilityMiles, 10)
        XCTAssertNil(ap.first { $0.id == "iem-HZE" }?.surfaceF)
        let ne = try StationFeeds.iem(fixture("iem_NE_RWIS.json"))
        XCTAssertEqual(ne.first { $0.id == "iem-NE000" }?.surfaceF ?? 0, 32, accuracy: 0.1, "the 11° sensor is 13° colder than the air: broken")
        XCTAssertThrowsError(try StationFeeds.iem(Data("{}".utf8)))
    }

    func testIce() {
        XCTAssertEqual(risk(ob(surface: 28, air: 30, pavement: .wet)), .roads)
        XCTAssertEqual(risk(ob(surface: 28, air: 30, pavement: .frozen)), .roads)
        XCTAssertEqual(risk(ob(surface: 28, air: 30, pavement: .dry)), .none)
        XCTAssertEqual(risk(ob(surface: 25, air: 26, dew: 26)), .bridges, "frost")
        XCTAssertEqual(risk(ob(surface: 34, air: 30, pavement: .wet)), .bridges)
        XCTAssertEqual(risk(ob(surface: 45, air: 30, pavement: .wet)), .none)
        XCTAssertEqual(risk(ob(air: 31, codes: ["-FZRA"])), .roads)
        XCTAssertEqual(risk(ob(air: 34, codes: ["-RA"])), .bridges)
        XCTAssertEqual(risk(ob(air: 30, codes: ["-SN"])), .bridges)
        XCTAssertEqual(risk(ob(air: 5, codes: ["-SN"])), .none, "dry powder")
        XCTAssertEqual(risk(ob(air: 40, codes: ["RA"])), .none)
        XCTAssertEqual(risk(ob(air: 20)), .none)
    }

    func testOldStationsArentUsed() {
        XCTAssertNil(BlackIce.risk(at: home, obs: [ob(surface: 28, pavement: .wet, age: 3 * 3600)], now: now))
        // A road station a bit further away beats the airport.
        let road = ob("road", at: Geo.destination(from: home, bearingDegrees: 90, miles: 8), surface: 40, air: 33, pavement: .wet)
        XCTAssertNil(BlackIce.risk(at: home, obs: [ob("air", air: 33, codes: ["SN"]), road], now: now))
    }

    func testBridges() throws {
        let list = BridgeList.shared
        XCTAssertGreaterThan(list.count, 50_000)
        // The Red River bridges between Grand Forks and East Grand Forks.
        XCTAssertFalse(list.near(GeoPoint(lat: 47.927, lon: -97.027), miles: 1).isEmpty)
        for i in stride(from: 0, to: list.count - 1, by: 997) { XCTAssertLessThanOrEqual(list.lat[i], list.lat[i + 1]) }
    }

    func packed(_ rows: [(GeoPoint, String)]) -> BridgeList {
        var d = Data("HZB1".utf8)
        let names = rows.map(\.1).joined(separator: "\n")
        func add(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        add(UInt32(rows.count)); add(UInt32(names.utf8.count)); d.append(Data(names.utf8))
        for (i, r) in rows.enumerated().sorted(by: { $0.element.0.lat < $1.element.0.lat }) {
            add(UInt32(bitPattern: Int32((r.0.lat * 1e5).rounded()))); add(UInt32(bitPattern: Int32((r.0.lon * 1e5).rounded()))); add(UInt32(i))
        }
        return BridgeList(data: d)
    }

    func testBridgeAheadAlert() throws {
        func north(_ m: Double) -> GeoPoint { Geo.destination(from: home, bearingDegrees: 0, miles: m) }
        let roads = HazardStore()
        roads.set(StateRoads(state: .nd, reports: [RoadReport(id: "i29", state: .nd, kind: .condition, condition: .normal, route: "I 29", title: "x", lines: [[north(-5), north(5)]])], checked: now))
        let list = packed([(north(0.3), "County Road 4"), (north(0.35), "ND 200"), (north(0.7), "I-29 NB")])
        let w = WinterStore(roads: roads, bridges: { list }, towns: { [] })
        let ctx = AheadContext(position: home, heading: 0, speedMPH: 60)
        XCTAssertTrue(w.iceAlerts(ctx, now: now, layerID: "hazards.ice").isEmpty, "no ice, no alert")
        w.setObs([ob(surface: 34, air: 30, pavement: .wet)], from: StationFeeds.minnesotaURL)
        let a = try XCTUnwrap(w.iceAlerts(ctx, now: now, layerID: "hazards.ice").first)
        XCTAssertEqual(a.miles, 0.7, accuracy: 0.02, "the overpasses above you are skipped")
        XCTAssertEqual(a.spoken, "Black ice is likely on the bridge ahead, in three quarters of a mile. Pavement nearby is 34 degrees.")
        roads.settings.iceAhead = false
        XCTAssertTrue(w.iceAlerts(ctx, now: now, layerID: "hazards.ice").isEmpty)
    }

    func testWhiteout() throws {
        let town = LocalTown(name: "Finley", state: "ND", point: Geo.destination(from: home, bearingDegrees: 90, miles: 6))
        let w = WinterStore(roads: HazardStore(), bridges: { BridgeList(data: Data()) }, towns: { [town] })
        w.setRefuges(try RefugeFeeds.restAreas(fixture("nd_restareas.json"), state: .nd), key: "ND")
        w.setObs([ob(at: Geo.destination(from: home, bearingDegrees: 0, miles: 9), vis: 0.25)], from: StationFeeds.minnesotaURL)
        let ctx = AheadContext(position: home, heading: 0, speedMPH: 40)
        let a = try XCTUnwrap(w.whiteoutAlerts(ctx, now: now, layerID: "hazards.whiteout").first)
        XCTAssertTrue(a.spoken.hasPrefix("Low visibility. A quarter mile at a station 9 miles away. The nearest place to stop is Finley, 6 miles"), a.spoken)
        XCTAssertTrue(a.spoken.hasSuffix("The way there isn't checked."))
        w.setObs([ob(vis: 0.25, age: 7200)], from: StationFeeds.minnesotaURL)
        XCTAssertTrue(w.whiteoutAlerts(ctx, now: now, layerID: "x").isEmpty, "an old reading")
        w.setObs([ob(vis: 3)], from: StationFeeds.minnesotaURL)
        XCTAssertTrue(w.whiteoutAlerts(ctx, now: now, layerID: "x").isEmpty)
    }

    func testBrokenVisibilitySensor() {
        var road = ob("road", vis: 0.06)
        road.roadStation = true
        XCTAssertEqual(Whiteout.low([road], limit: 0.5, now: now).count, 1, "nothing to compare with: believe it")
        XCTAssertEqual(Whiteout.low([road, ob("airport", vis: 10)], limit: 0.5, now: now).count, 0)
        XCTAssertEqual(Whiteout.low([road, ob("airport", vis: 2)], limit: 0.5, now: now).count, 1)
    }

    func testBlowingSnowCamerasRestAreas() throws {
        let d = try BlowingSnowIndex.parse(fixture("wssi_day1.json"))
        XCTAssertEqual(Set(d.map(\.name)), ["Minor", "Moderate"])
        XCTAssertEqual(d.first?.end, WxDate.iso("2026-12-24T00:00:00Z"))
        XCTAssertThrowsError(try BlowingSnowIndex.parse(Data(#"{"error":{"code":500}}"#.utf8)))
        for (s, f) in [(HazardState.nd, "nd_cameras.json"), (.sd, "sd_cameras.json"), (.sd, "sd_rwis.json"), (.mn, "mn_cameras.json"), (.ne, "ne_cameras.json")] {
            let c = try CameraFeeds.parse(fixture(f), state: s)
            XCTAssertFalse(c.isEmpty, f)
            XCTAssertTrue(c.allSatisfy { !$0.views.isEmpty && $0.views.allSatisfy { !$0.url.absoluteString.contains("m3u8") } }, f)
        }
        XCTAssertEqual(try CameraFeeds.parse(fixture("nd_cameras.json"), state: .nd).first?.name, "Ray (US 2 MP 51.3)")
        XCTAssertFalse(try RefugeFeeds.restAreas(fixture("ne_cameras.json"), state: .ne).isEmpty)
        XCTAssertEqual(try RefugeFeeds.shelters(Data(#"{"type":"FeatureCollection","features":[]}"#.utf8)).count, 0)
    }

    func testStuckReports() {
        func r(_ text: String, _ precision: LocalPlacePrecision, age: TimeInterval = 600) -> LocalReport {
            LocalReport(id: text, source: "s", sourceKind: .scanner, postedAt: now.addingTimeInterval(-age), text: text, place: LocalPlace(lat: 47, lon: -97, precision: precision))
        }
        let list = [r("Semi jackknifed on Highway 2", .exact), r("Car in the ditch", .county), r("Truck stuck in snow", .town, age: 8 * 3600), r("Two inch hail", .exact)]
        XCTAssertEqual(StuckReports.from(list, now: now).map(\.text), ["Semi jackknifed on Highway 2"])
    }

    func testMapStylesAreValid() {
        let layers: [any MapLayerModule] = [ClosuresLayer(), ConditionsLayer(), IncidentsLayer(HazardsInfo.incidents), IncidentsLayer(HazardsInfo.stuck), IceLayer(),
                                            WhiteoutLayer(), DriftingLayer(), CamerasLayer(), PlowsLayer(), PlowedLayer()]
        let ground: [any MapLayerModule] = [MudLayer(), WaterLayer(), HydroLayer(), DeerLayer()]
        XCTAssertEqual(Set((layers + ground).map(\.info.id)), Set(HazardsInfo.layers.map(\.id)))
        for l in layers {
            XCTAssertTrue(l.presets.contains(MapPreset.winterID))
            let sources = Set(l.sources(in: MapEnvironment()).map(\.id))
            for s in l.styleLayers(in: MapEnvironment()) {
                XCTAssertTrue(s.id.hasPrefix(l.info.id + "."))
                XCTAssertTrue(sources.contains(s.source ?? ""))
            }
            for i in l.images { XCTAssertTrue(i.name.hasPrefix(l.info.id + ".")) }
        }
    }
}

/// A preset turns off every layer that isn't in it, and driving alerts only work while their layer is on.
final class PresetAlertTests: XCTestCase {
    func testNoPresetTurnsOffASafetyAlert() {
        let layers: [any MapLayerModule] = [ClosuresLayer(), IceLayer(), WhiteoutLayer(), MudLayer(), WaterLayer(), HydroLayer(), DeerLayer()]
        for preset in MapPreset.all {
            var s = MapSettings()
            s.apply(preset, layers: layers.map(\.info), members: Dictionary(uniqueKeysWithValues: layers.map { ($0.info.id, $0.presets) }), profile: "p")
            for l in layers { XCTAssertTrue(s.isVisible(l.info, profile: "p"), "\(preset.title) turns off \(l.info.id)") }
        }
    }
}
