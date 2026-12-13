import XCTest
import ChaseKit
import StormRadioCore
@testable import MapCore

// Spec 23: state, county, country and NWS office lines.
final class BordersTests: XCTestCase {
    private func layer(_ layers: [JSONValue], _ id: String) -> JSONValue? { layers.first { $0["id"]?.stringValue == id } }

    func testBundledBorderTiles() throws {
        let url = try XCTUnwrap(MapResources.bordersURL)
        let data = try Data(contentsOf: url)
        let header = try PMTilesHeader(data: data.prefix(127))
        XCTAssertTrue(header.mapLibreCanRead, "gzip tiles")
        XCTAssertEqual(header.minZoom, 0, "lines show zoomed all the way out")
        XCTAssertGreaterThanOrEqual(header.maxZoom, 10)
        XCTAssertTrue(header.contains(lat: 31, lon: -99), "Texas")
        XCTAssertTrue(header.contains(lat: 44, lon: -85), "Michigan")
        XCTAssertLessThan(data.count, 6_000_000, "keep the app small")
    }

    func testDefaults() {
        let b = BorderSettings()
        XCTAssertEqual(b.states.color, MapLineStyle.white)
        XCTAssertFalse(b.states.dashed)
        XCTAssertTrue(b.states.casing)
        XCTAssertGreaterThanOrEqual(b.states.width, 2.25, "bold")
        XCTAssertEqual(b.counties.opacity, 0.6)
        XCTAssertLessThan(b.counties.width, 1.25, "thin")
        XCTAssertEqual(b.countyMinZoom, 0, "always")
        XCTAssertTrue(MapEngineInfo.layer(MapEngineInfo.states).defaultVisible)
        XCTAssertTrue(MapEngineInfo.layer(MapEngineInfo.country).defaultVisible)
        XCTAssertFalse(MapEngineInfo.layer(MapEngineInfo.cwa).defaultVisible)
    }

    func testLineLayersFollowSettings() throws {
        var env = MapEnvironment(overImagery: true)
        env.borders.states = MapLineStyle(width: 4, opacity: 0.5, color: MapLineStyle.yellow, dashed: true, casing: false)
        let layers = BorderLayer(.states).styleLayers(in: env)
        XCTAssertEqual(layers.map(\.id), ["map.states.line.casing", "map.states.line"])
        let line = layers[1].json
        XCTAssertEqual(line["source"]?.stringValue, "map.states")
        XCTAssertEqual(line["source-layer"]?.stringValue, "states")
        XCTAssertEqual(line["minzoom"]?.doubleValue, 0, "every zoom")
        XCTAssertEqual(line["paint"]?["line-color"]?.stringValue, MapLineStyle.yellow)
        XCTAssertEqual(line["paint"]?["line-opacity"]?.doubleValue, 0.5)
        XCTAssertNotNil(line["paint"]?["line-dasharray"])
        XCTAssertEqual(layers[0].json["paint"]?["line-opacity"]?.doubleValue, 0, "outline off")
        XCTAssertEqual(layers[0].json["paint"]?["line-color"]?.stringValue, MapLineStyle.black, "a light line gets a dark outline")
    }

    func testCasingContrastsAndStreetMapReverse() {
        let white = BorderSettings.defaultStates
        XCTAssertEqual(white.colors(in: MapEnvironment(overImagery: true)).line, MapLineStyle.white)
        XCTAssertEqual(white.colors(in: MapEnvironment(overImagery: true)).casing, MapLineStyle.black)
        // Light street map: drawn dark with a light outline.
        let street = white.colors(in: MapEnvironment(overImagery: false))
        XCTAssertFalse(MapLineStyle.isLight(street.line))
        XCTAssertEqual(street.casing, MapLineStyle.white)
        // Dark street map keeps white.
        XCTAssertEqual(white.colors(in: MapEnvironment(overImagery: false, darkMap: true)).line, MapLineStyle.white)
        let black = MapLineStyle(width: 2, color: MapLineStyle.black)
        XCTAssertEqual(black.colors(in: MapEnvironment(overImagery: true)).casing, MapLineStyle.white)
    }

    func testCountyMinZoomAndLabels() {
        var env = MapEnvironment()
        let ids = CountyLinesLayer().styleLayers(in: env).map(\.id)
        XCTAssertEqual(ids, ["map.counties.line.casing", "map.counties.line", "map.counties.label"])
        XCTAssertEqual(CountyLinesLayer().styleLayers(in: env)[1].json["minzoom"]?.doubleValue, 0)
        env.borders.countyMinZoom = 6
        let layers = CountyLinesLayer().styleLayers(in: env)
        XCTAssertEqual(layers[1].json["minzoom"]?.doubleValue, 6)
        XCTAssertEqual(layers[2].json["source-layer"]?.stringValue, "county_labels")
    }

    func testCountyCardFromTap() throws {
        let layer = CountyLinesLayer()
        XCTAssertTrue(layer.cards(at: GeoPoint(lat: 46.877, lon: -96.83), zoom: 4).isEmpty, "too far out")
        let card = try XCTUnwrap(layer.cards(at: GeoPoint(lat: 46.877, lon: -96.83), zoom: 9).first)
        XCTAssertEqual(card.id, "county:38017")
        XCTAssertEqual(layer.cards(at: GeoPoint(lat: 42.73, lon: -84.55), zoom: 9).first?.id, "county:26065")
    }

    func testComposerHidesBaseStateLinesWhileOn() throws {
        for style in [BaseMapStyle.liberty, .positron, .dark, .fiord] {
            let options = MapStyleOptions(baseMode: .map, baseStyle: style)
            let on = MapStyleComposer.compose(options: options, layers: [ComposerLayer(BorderLayer(.states), visible: true),
                                                                         ComposerLayer(BorderLayer(.country), visible: false)],
                                              env: MapEnvironment(overImagery: false))
            let stateBase = try XCTUnwrap(on.baseHiddenBy[MapEngineInfo.states], "\(style)")
            XCTAssertFalse(stateBase.isEmpty)
            let countryBase = try XCTUnwrap(on.baseHiddenBy[MapEngineInfo.country], "\(style)")
            let layers = try XCTUnwrap(on.style["layers"]?.arrayValue)
            for id in stateBase {
                XCTAssertEqual(layer(layers, id)?["layout"]?["visibility"]?.stringValue, "none", "\(style) \(id)")
            }
            for id in countryBase {
                XCTAssertNotEqual(layer(layers, id)?["layout"]?["visibility"]?.stringValue, "none", "country layer is off: keep the base's")
            }
            XCTAssertTrue(on.problems.isEmpty, "\(on.problems)")
        }
        // Over imagery (Imagery + labels keeps the base map's boundary lines).
        let hybrid = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .hybrid),
                                              layers: [ComposerLayer(BorderLayer(.states), visible: true)], env: MapEnvironment())
        XCTAssertFalse((hybrid.baseHiddenBy[MapEngineInfo.states] ?? []).isEmpty)
    }

    func testBordersDrawAboveRoadsBelowAlerts() throws {
        let options = MapStyleOptions(baseMode: .hybrid)
        let composed = MapStyleComposer.compose(options: options, layers: [
            ComposerLayer(NWSAlertsLayer(.warning), visible: true),
            ComposerLayer(BorderLayer(.states), visible: true),
            ComposerLayer(CountyLinesLayer(), visible: true),
        ], env: MapEnvironment())
        let all = try XCTUnwrap(composed.style["layers"]?.arrayValue)
        let ids = all.compactMap { $0["id"]?.stringValue }
        let state = try XCTUnwrap(ids.firstIndex(of: "map.states.line"))
        let county = try XCTUnwrap(ids.firstIndex(of: "map.counties.line"))
        let alertFill = try XCTUnwrap(ids.firstIndex(of: "map.warnings.fill"))
        let imagery = try XCTUnwrap(ids.firstIndex(of: MapStyleComposer.imageryLayerID))
        let lastRoad = try XCTUnwrap(all.lastIndex { ($0["id"]?.stringValue ?? "").hasPrefix("base-") && $0["type"]?.stringValue == "line" })
        XCTAssertLessThan(imagery, county)
        XCTAssertLessThan(county, state, "state lines over county lines")
        XCTAssertLessThan(state, alertFill, "alerts over borders")
        XCTAssertLessThan(lastRoad, county, "borders over the base map's roads")
    }

    func testPresetsNeverTurnBordersOff() {
        var s = MapSettings()
        let infos = MapEngineInfo.layers
        s.apply(.chase, layers: infos, members: [:], profile: "p")
        XCTAssertTrue(s.isVisible(MapEngineInfo.layer(MapEngineInfo.states), profile: "p"))
        XCTAssertTrue(s.isVisible(MapEngineInfo.layer(MapEngineInfo.country), profile: "p"))
        s.setVisible(true, layer: MapEngineInfo.counties, profile: "p")
        s.apply(.nightPhoto, layers: infos, members: [:], profile: "p")
        XCTAssertTrue(s.isVisible(MapEngineInfo.layer(MapEngineInfo.counties), profile: "p"))
        XCTAssertFalse(s.isVisible(MapEngineInfo.layer(MapEngineInfo.chasers), profile: "p"))
    }

    func testAlertLookScalesFillAndOutline() throws {
        var env = MapEnvironment()
        env.alertLook = MapAlertLook(fillOpacity: 0.14, outlineWidth: 5)
        let layers = NWSAlertsLayer(.warning).styleLayers(in: env)
        XCTAssertEqual(try XCTUnwrap(layers[0].json["paint"]?["fill-opacity"]?.doubleValue), 0.14, accuracy: 0.0001)
        let width = try XCTUnwrap(layers[1].json["paint"]?["line-width"]?.arrayValue)
        XCTAssertEqual(try XCTUnwrap(width.last?.doubleValue), 2, accuracy: 0.0001, "twice the default thickness")
        let watch = NWSAlertsLayer(.watch).styleLayers(in: env)
        XCTAssertEqual(try XCTUnwrap(watch[0].json["paint"]?["fill-opacity"]?.doubleValue), 0.08, accuracy: 0.0001, "half, like warnings")
    }

    func testOldSettingsGetBorderDefaultsAndPartialMerges() throws {
        // A settings file from before spec 23, and one with only the state color changed.
        let old: JSONValue = ["map": ["imageryOpacity": 0.5]]
        var chase = ChaseSettings()
        chase.modules = old.objectValue ?? [:]
        let m = chase.module(MapSettings.self)
        XCTAssertEqual(m.imageryOpacity, 0.5)
        XCTAssertEqual(m.borders, BorderSettings())
        XCTAssertEqual(m.alertLook, MapAlertLook())
        let partial: JSONValue = ["map": ["borders": ["states": ["color": "#FFD60A"]], "alertLook": ["outlineWidth": 4]]]
        chase.modules = partial.objectValue ?? [:]
        let p = chase.module(MapSettings.self)
        XCTAssertEqual(p.borders.states.color, "#FFD60A")
        XCTAssertEqual(p.borders.states.width, BorderSettings.defaultStates.width)
        XCTAssertEqual(p.borders.counties, BorderSettings.defaultCounties)
        XCTAssertEqual(p.alertLook.outlineWidth, 4)
        XCTAssertEqual(p.alertLook.fillOpacity, MapAlertLook.defaultFill)
    }

    func testSummaryText() {
        XCTAssertEqual(BorderSettings.defaultStates.summary, "Bold white, solid, with outline, 100%")
        XCTAssertEqual(MapLineStyle(width: 1, opacity: 0.6, color: "#123456", dashed: true, casing: false).summary,
                       "Thin custom color, dashed, 60%")
    }
}
