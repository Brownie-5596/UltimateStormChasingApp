import XCTest
import ChaseKit
import MapCore
import StormRadioCore
@testable import MapToolsCore

final class LayerTests: XCTestCase {
    private func drive(_ store: MapToolsStore, from p: GeoPoint, heading: Double, mph: Double = 60) -> [DrivingAlert] {
        ToolRoutesLayer(store: store).drivingAlerts(AheadContext(position: p, heading: heading, speedMPH: mph, time: Grid.now))
    }

    func testStormSideAlertOnlyWithFreshStorms() {
        let store = MapToolsStore()
        store.storms = [Grid.storm(0, 0, toward: 45, mph: 20)]
        let a = drive(store, from: Grid.p(-1, -12), heading: 0)
        XCTAssertEqual(a.first?.priority, 3)
        XCTAssertTrue(a.first?.spoken.contains("back right side") ?? false)
        XCTAssertTrue(drive(store, from: Grid.p(-1, -12), heading: 180).isEmpty)
        store.storms = [Grid.storm(0, 0, toward: 45, mph: 20, age: 11 * 60)]
        XCTAssertTrue(drive(store, from: Grid.p(-1, -12), heading: 0).isEmpty)
        store.storms = [Grid.storm(0, 0, toward: 45, mph: 20)]
        store.settings.stormSideAlerts = false
        XCTAssertTrue(drive(store, from: Grid.p(-1, -12), heading: 0).isEmpty)
    }

    func testBusyAndDeadZoneAlertsFollowTheRoad() {
        let store = MapToolsStore()
        store.network = RoadNetwork([Grid(size: 15).graph()])
        store.cars = (0..<7).map { .init(point: Grid.p(4 + Double($0) * 0.2, 0), time: Grid.now) }
        store.spots = [6.0, 7].map { .init(point: Grid.p($0, 0), time: Grid.now.addingTimeInterval(-86400), worked: false) }
        let a = drive(store, from: Grid.p(0.4, 0), heading: 90)
        XCTAssertEqual(a.map(\.priority), [2, 1])
        XCTAssertTrue(a[0].title.contains("7 chasers"))
        XCTAssertTrue(drive(store, from: Grid.p(0.4, 0), heading: 270).isEmpty)
        XCTAssertTrue(drive(store, from: Grid.p(0.4, 0), heading: 90, mph: 5).isEmpty)
    }

    func testLayersFollowTheMapRules() {
        let env = MapEnvironment()
        for l in [ToolRoutesLayer(store: MapToolsStore()), ChaserTrafficLayer(), CellSignalLayer()] as [any MapLayerModule] {
            let ids = Set(l.sources(in: env).map(\.id))
            for s in l.styleLayers(in: env) {
                XCTAssertTrue(s.id.hasPrefix(l.info.id + "."))
                XCTAssertTrue(ids.contains(s.source ?? ""))
            }
        }
        XCTAssertTrue(ModuleRegistry([MapToolsInfo.manifest]).problems.isEmpty)
        XCTAssertEqual(MapToolsInfo.state(ofFile: "routing-nd.json"), "ND")
        XCTAssertNil(MapToolsInfo.state(ofFile: "roads-nd.json"))
    }

    func testTappingAStorm() {
        let store = MapToolsStore(), layer = ToolRoutesLayer(store: store)
        store.storms = [Grid.storm(0, 0, toward: 90, mph: 30, age: 600)]
        // It has moved 5 miles since.
        XCTAssertNotNil(layer.card(at: Grid.p(5, 1), now: Grid.now))
        XCTAssertNil(layer.card(at: Grid.p(-2, 0), now: Grid.now))
    }

    func testRouteGeoJSON() throws {
        let r = try Grid(size: 5).router().route(from: Grid.p(0, 0), to: Grid.p(3, 0), depart: Grid.now)
        let storm = Grid.storm(-14, 0, toward: 90, mph: 30)
        let b = ToolRoutesLayer.geoJSON(route: r, storm: storm, network: nil, now: Grid.now)
        XCTAssertEqual(b.features.count, 7 * 2 + 1 + 2, "a circle and a hook side for each 10 minutes, the path, the route and its end")
        let old = Grid.storm(-14, 0, toward: 90, mph: 30, age: 4000)
        XCTAssertEqual(ToolRoutesLayer.geoJSON(route: r, storm: old, network: nil, now: Grid.now).features.count, 2, "no path drawn from an old position")
    }

    func testSignalDotsKeepTheNewest() {
        let old = SignalMap.Spot(point: Grid.p(0, 0), time: Grid.now.addingTimeInterval(-1000), worked: false)
        let new = SignalMap.Spot(point: Grid.p(0.01, 0), time: Grid.now, worked: true, latencyMs: 90)
        let b = CellSignalLayer.geoJSON([new, old])
        XCTAssertEqual(b.features.count, 1)
        XCTAssertEqual(b.features[0]["properties"]?["q"]?.stringValue, "good")
    }

    func testSettingsReadOldFiles() throws {
        let s = try JSONDecoder().decode(MapToolsSettings.self, from: JSONEncoder().encode(MapToolsSettings.defaults))
        XCTAssertEqual(s, .defaults)
    }
}

/// A preset turns off every layer that isn't in it, and driving alerts only work while their layer is on.
final class PresetAlertTests: XCTestCase {
    func testNoPresetTurnsOffASafetyAlert() {
        let layers: [any MapLayerModule] = [ToolRoutesLayer(store: MapToolsStore())]
        for preset in MapPreset.all {
            var s = MapSettings()
            s.apply(preset, layers: layers.map(\.info), members: Dictionary(uniqueKeysWithValues: layers.map { ($0.info.id, $0.presets) }), profile: "p")
            for l in layers { XCTAssertTrue(s.isVisible(l.info, profile: "p"), "\(preset.title) turns off \(l.info.id)") }
        }
    }
}
