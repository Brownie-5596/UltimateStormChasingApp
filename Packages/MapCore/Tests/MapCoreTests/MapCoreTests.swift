import XCTest
import ChaseKit
import StormRadioCore
@testable import MapCore

// MARK: - Style JSON helpers

final class StyleJSONTests: XCTestCase {
    func testLiteralsAndSubscripts() {
        var v: JSONValue = ["a": 1, "b": [true, "x", 2.5], "c": ["d": "e"]]
        XCTAssertEqual(v["a"]?.doubleValue, 1)
        XCTAssertEqual(v["b"]?.arrayValue?.count, 3)
        XCTAssertEqual(v["c"]?["d"]?.stringValue, "e")
        v["a"] = "changed"
        XCTAssertEqual(v["a"]?.stringValue, "changed")
        XCTAssertNil(v["missing"])
    }

    func testCompactJSONRoundTrips() throws {
        let v: JSONValue = ["url": "https://example.com/{z}/{x}/{y}", "n": 3]
        let text = v.compactJSON
        XCTAssertTrue(text.contains("https://example.com/{z}/{x}/{y}"), "slashes must not be escaped")
        XCTAssertEqual(JSONValue.parse(text), v)
    }
}

// MARK: - Imagery

final class ImageryTests: XCTestCase {
    func testUSGSIsDefaultAndOffline() {
        let s = ImageryCatalog.resolve(id: "nope", hasKey: { _ in false })
        XCTAssertEqual(s.id, ImageryCatalog.usgsID)
        XCTAssertTrue(s.offlineAllowed)
        XCTAssertNotNil(s.sharper, "USGS gets the sharper NAIP layer above its own zoom limit")
    }

    func testEsriHiddenWithoutKey() {
        let without = ImageryCatalog.available(hasKey: { _ in false }).map(\.id)
        XCTAssertFalse(without.contains(ImageryCatalog.esriID))
        let with = ImageryCatalog.available(hasKey: { $0 == ImageryCatalog.esriKeyAccount }).map(\.id)
        XCTAssertTrue(with.contains(ImageryCatalog.esriID))
        // Asking for Esri without a key falls back to USGS.
        XCTAssertEqual(ImageryCatalog.resolve(id: ImageryCatalog.esriID, hasKey: { _ in false }).id, ImageryCatalog.usgsID)
        XCTAssertEqual(ImageryCatalog.resolve(id: ImageryCatalog.esriID, hasKey: { _ in true }).id, ImageryCatalog.esriID)
    }

    func testEsriKeyGoesIntoTileURLEncoded() {
        let esri = ImageryCatalog.esri
        XCTAssertFalse(esri.offlineAllowed, "Esri's terms don't allow saving tiles for offline use")
        XCTAssertTrue(esri.attribution.contains("Esri"))
        let urls = esri.tileURLs(key: "a+b/c")
        XCTAssertTrue(urls.allSatisfy { $0.contains("token=a%2Bb%2Fc") }, "\(urls)")
        XCTAssertFalse(urls.contains { $0.contains("{key}") })
    }

    func testRasterSourceSpec() {
        let spec = ImageryCatalog.usgs.source(id: "imagery", key: nil).spec
        XCTAssertEqual(spec["type"]?.stringValue, "raster")
        XCTAssertEqual(spec["maxzoom"]?.doubleValue, Double(ImageryCatalog.usgs.maxzoom))
        XCTAssertNotNil(spec["attribution"]?.stringValue)
    }
}

// MARK: - Base map

final class BaseMapTests: XCTestCase {
    func testBundledResources() throws {
        for style in BaseMapStyle.allCases {
            let json = try XCTUnwrap(MapResources.styleJSON(style), "\(style) style missing")
            XCTAssertNotNil(json["layers"]?.arrayValue)
        }
        XCTAssertNotNil(MapResources.countiesURL)
        let root = try XCTUnwrap(MapResources.root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("glyphs/Noto Sans Regular/0-255.pbf").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("sprites/ofm@2x.png").path))
        XCTAssertTrue(MapResources.glyphsTemplate.contains("{fontstack}/{range}.pbf"))
    }

    func testResolvedStyle() {
        XCTAssertEqual(BaseMapStyle.resolved(chosen: .positron, mode: .map, night: false), .positron)
        XCTAssertTrue(BaseMapStyle.resolved(chosen: .positron, mode: .map, night: true).isDark)
        XCTAssertEqual(BaseMapStyle.resolved(chosen: .fiord, mode: .map, night: true), .fiord)
        XCTAssertFalse(BaseMapStyle.resolved(chosen: .positron, mode: .hybrid, night: false).isDark)
        XCTAssertTrue(BaseMapStyle.resolved(chosen: .liberty, mode: .hybrid, night: true).isDark)
    }

    private func parts(_ mode: BaseMode, offline: URL? = nil) throws -> BaseMapParts {
        BaseMap.parts(style: try XCTUnwrap(MapResources.styleJSON(.liberty)), mode: mode, offlineFile: offline)
    }

    func testMapModeKeepsEverythingButExtrusions() throws {
        let p = try parts(.map)
        let all = p.background + p.shapes + p.labels
        XCTAssertFalse(p.background.isEmpty)
        XCTAssertFalse(p.shapes.isEmpty)
        XCTAssertFalse(p.labels.isEmpty)
        XCTAssertTrue(all.allSatisfy { ($0["id"]?.stringValue ?? "").hasPrefix("base-") })
        XCTAssertFalse(all.contains { $0["type"]?.stringValue == "fill-extrusion" })
        XCTAssertTrue(p.labels.allSatisfy { $0["type"]?.stringValue == "symbol" })
        // Every layer points at a source that exists.
        for l in all { if let s = l["source"]?.stringValue { XCTAssertNotNil(p.sources[s], "missing source \(s)") } }
    }

    func testHybridKeepsOnlyRoadsAndLabels() throws {
        let p = try parts(.hybrid)
        XCTAssertTrue(p.background.isEmpty, "imagery shows through")
        XCTAssertFalse(p.labels.isEmpty)
        let shapeTypes = Set(p.shapes.compactMap { $0["type"]?.stringValue })
        XCTAssertEqual(shapeTypes, ["line"])
        XCTAssertFalse(p.shapes.contains { ($0["id"]?.stringValue ?? "").contains("tunnel") })
        XCTAssertTrue(p.labels.contains { ($0["source-layer"]?.stringValue) == "place" })
    }

    func testImageryOnlyHasNoBaseLayers() throws {
        let p = try parts(.imagery)
        XCTAssertTrue((p.background + p.shapes + p.labels).isEmpty)
    }

    func testOfflineFileReplacesOnlineTiles() throws {
        let file = URL(fileURLWithPath: "/tmp/Application Support/basemap-chase.pmtiles")
        let p = try parts(.map, offline: file)
        let urls = p.sources.values.compactMap { $0["url"]?.stringValue }
        XCTAssertTrue(urls.contains { $0.hasPrefix("pmtiles://file://") }, "\(urls)")
        XCTAssertFalse(urls.contains { $0.contains("openfreemap") })
    }

    func testPickFilePrefersBiggestCoveringFile() throws {
        func header(_ w: Double, _ s: Double, _ e: Double, _ n: Double) throws -> PMTilesHeader {
            try PMTilesHeader(data: PMTilesFixture.header(minLon: w, minLat: s, maxLon: e, maxLat: n))
        }
        let nd = OfflineLayerFile(module: "basemap", name: "basemap-nd.pmtiles", url: URL(fileURLWithPath: "/a"), region: "ND",
                                  header: try header(-104.1, 45.9, -96.5, 49.0))
        let all = OfflineLayerFile(module: "basemap", name: "basemap-chase.pmtiles", url: URL(fileURLWithPath: "/b"), region: "CHASE",
                                   header: try header(-104.1, 36.9, -89.4, 49.4))
        XCTAssertEqual(BaseMap.pickFile([nd, all], center: (46.9, -96.8))?.name, "basemap-chase.pmtiles")
        XCTAssertEqual(BaseMap.pickFile([nd], center: (41.2, -96.0))?.name, nil, "Omaha isn't in the ND file")
        XCTAssertEqual(BaseMap.pickFile([nd, all], center: nil)?.name, "basemap-chase.pmtiles")
    }
}

// MARK: - Composer

private struct TestLayer: MapLayerModule {
    var info: MapLayerInfo
    var extraSourceID: String? = nil
    var badLayerID: String? = nil

    func sources(in env: MapEnvironment) -> [MapSource] {
        var s: [MapSource] = [.liveGeoJSON(info.id)]
        if let extraSourceID { s.append(.liveGeoJSON(extraSourceID)) }
        return s
    }

    func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        var l = [
            MapStyleLayer(id: info.id + ".fill", kind: .fill, source: info.id, paint: ["fill-color": "#FF0000"]),
            MapStyleLayer(id: info.id + ".dots", kind: .circle, source: info.id),
        ]
        if let badLayerID { l.append(MapStyleLayer(id: badLayerID, kind: .line, source: info.id)) }
        l.append(MapStyleLayer(id: info.id + ".ghost", kind: .line, source: info.id + ".nowhere"))
        return l
    }
}

final class ComposerTests: XCTestCase {
    private func info(_ id: String, _ group: MapLayerGroup, order: Int = 0) -> MapLayerInfo {
        MapLayerInfo(id: id, title: id, group: group, systemImage: "square", order: order)
    }

    private func ids(_ c: ComposedStyle) -> [String] {
        c.style["layers"]?.arrayValue?.compactMap { $0["id"]?.stringValue } ?? []
    }

    func testStackingOrder() throws {
        let roads = TestLayer(info: info("roads.closures", .roads))
        let warn = TestLayer(info: info("weather.thing", .weather))
        let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .hybrid), layers: [
            ComposerLayer(warn, visible: true), ComposerLayer(roads, visible: true),
        ], env: MapEnvironment())
        let order = ids(c)
        let imagery = try XCTUnwrap(order.firstIndex(of: MapStyleComposer.imageryLayerID))
        let roadFill = try XCTUnwrap(order.firstIndex(of: "roads.closures.fill"))
        let warnFill = try XCTUnwrap(order.firstIndex(of: "weather.thing.fill"))
        let layerList = c.style["layers"]?.arrayValue ?? []
        let firstLabel = try XCTUnwrap(layerList.firstIndex { l in
            (l["id"]?.stringValue ?? "").hasPrefix("base-") && l["type"]?.stringValue == "symbol"
        })
        let roadDots = try XCTUnwrap(order.firstIndex(of: "roads.closures.dots"))
        let warnDots = try XCTUnwrap(order.firstIndex(of: "weather.thing.dots"))
        XCTAssertLessThan(imagery, roadFill)
        XCTAssertLessThan(roadFill, warnFill, "weather draws above roads")
        XCTAssertLessThan(warnFill, firstLabel, "shapes go under the base map's labels")
        XCTAssertLessThan(firstLabel, roadDots, "points go above the labels")
        XCTAssertLessThan(roadDots, warnDots)
        XCTAssertEqual(c.imageryLayers.first, MapStyleComposer.imageryLayerID)
        XCTAssertTrue(c.imageryLayers.contains(MapStyleComposer.sharperImageryLayerID))
    }

    func testVisibilityLiveSourcesAndProblems() {
        let a = TestLayer(info: info("tools.a", .tools), extraSourceID: "wrong.prefix", badLayerID: "other.layer")
        let b = TestLayer(info: info("tools.a", .tools))
        let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .map), layers: [
            ComposerLayer(a, visible: false), ComposerLayer(b, visible: true),
        ], env: MapEnvironment(overImagery: false))
        XCTAssertEqual(c.styleLayers["tools.a"], ["tools.a.fill", "tools.a.dots"])
        XCTAssertEqual(c.liveSources, ["tools.a"])
        let fill = c.style["layers"]?.arrayValue?.first { $0["id"]?.stringValue == "tools.a.fill" }
        XCTAssertEqual(fill?["layout"]?["visibility"]?.stringValue, "none")
        XCTAssertTrue(c.problems.contains { $0.contains("wrong.prefix") })
        XCTAssertTrue(c.problems.contains { $0.contains("other.layer") })
        XCTAssertTrue(c.problems.contains { $0.contains("tools.a.ghost") })
        XCTAssertTrue(c.problems.contains { $0.contains("registered twice") })
        XCTAssertFalse(ids(c).contains(MapStyleComposer.imageryLayerID), "no imagery in map mode")
        XCTAssertEqual(c.style["version"]?.doubleValue, 8)
        XCTAssertNotNil(c.style["glyphs"]?.stringValue)
    }

    func testEsriKeyAndNightImagery() {
        let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .imagery, night: true, imagery: ImageryCatalog.esri,
                                                                  imageryKey: "KEY123", imageryOpacity: 0.6),
                                         layers: [], env: MapEnvironment())
        let tiles = c.style["sources"]?["imagery"]?["tiles"]?.arrayValue?.compactMap(\.stringValue) ?? []
        XCTAssertTrue(tiles.first?.contains("token=KEY123") ?? false)
        let layer = c.style["layers"]?.arrayValue?.first { $0["id"]?.stringValue == "imagery" }
        XCTAssertEqual(layer?["paint"]?["raster-opacity"]?.doubleValue, 0.6)
        XCTAssertNotNil(layer?["paint"]?["raster-brightness-max"])
        XCTAssertFalse(ids(c).contains(MapStyleComposer.sharperImageryLayerID), "Esri has no NAIP layer")
    }

    func testHillshadeOnlineAndFromFiles() throws {
        let online = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .map, hillshade: .awsTerrain), layers: [], env: MapEnvironment())
        XCTAssertEqual(online.style["sources"]?["hillshade"]?["type"]?.stringValue, "raster-dem")
        XCTAssertTrue(ids(online).contains("hillshade"))

        let header = try PMTilesHeader(data: PMTilesFixture.header(tileType: 2, tileCompression: 1))
        let file = OfflineLayerFile(module: "terrain", name: "terrain-nd.pmtiles", url: URL(fileURLWithPath: "/x/terrain-nd.pmtiles"),
                                    region: "ND", header: header)
        let offline = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .map, hillshade: .awsTerrain, terrainFiles: [file]),
                                               layers: [], env: MapEnvironment())
        XCTAssertFalse(ids(offline).contains("hillshade"))
        let id = "hillshade.\(file.key)"
        XCTAssertTrue(ids(offline).contains(id))
        XCTAssertEqual(offline.style["sources"]?[id]?["url"]?.stringValue?.hasPrefix("pmtiles://file://"), true)
    }

    func testBuiltInLayersComposeCleanly() {
        let layers: [any MapLayerModule] = [WarningsLayer(), MDLayer(), ReportsLayer(), ChasersLayer(), AreaLayer(),
                                            CountyLinesLayer(), DownloadTestLayer()]
        for mode in BaseMode.allCases {
            let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: mode), layers: layers.map { ComposerLayer($0, visible: true) },
                                             env: MapEnvironment(overImagery: mode.showsImagery))
            XCTAssertEqual(c.problems, [], "\(mode)")
            XCTAssertEqual(Set(c.liveSources), [WarningsLayer.source, MDLayer.source, ReportsLayer.source, ChasersLayer.source, AreaLayer.source])
            for l in layers where l.info.id != MapEngineInfo.downloadTest {
                XCTAssertFalse(c.styleLayers[l.info.id]?.isEmpty ?? true, "\(l.info.id) has no style layers")
            }
            // Every icon a symbol layer asks for is in the image list or the sprite.
            let images = Set(c.images.map(\.name))
            for l in c.style["layers"]?.arrayValue ?? [] where (l["id"]?.stringValue ?? "").hasPrefix("map.") {
                if let icon = l["layout"]?["icon-image"]?.stringValue { XCTAssertTrue(images.contains(icon), icon) }
            }
            // The style is valid JSON text.
            XCTAssertNotNil(JSONValue.parse(c.json))
        }
    }

    func testDownloadTestLayerUsesFiles() {
        let f = OfflineLayerFile(module: "test", name: "test-nd.pmtiles", url: URL(fileURLWithPath: "/x/test-nd.pmtiles"), region: "ND")
        let env = MapEnvironment(files: ["test": [f]])
        let c = MapStyleComposer.compose(options: MapStyleOptions(), layers: [ComposerLayer(DownloadTestLayer(), visible: true)], env: env)
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.styleLayers[MapEngineInfo.downloadTest]?.count, 2)
        let src = c.style["sources"]?["\(MapEngineInfo.downloadTest).\(f.key)"]
        XCTAssertEqual(src?["type"]?.stringValue, "vector")
    }
}

// MARK: - Settings

final class MapSettingsTests: XCTestCase {
    func testDefaults() {
        let s = MapSettings()
        XCTAssertEqual(s.imageryID, ImageryCatalog.usgsID)
        XCTAssertEqual(s.baseMode, .hybrid)
        XCTAssertTrue(s.drivingAlerts)
        XCTAssertEqual(Set(s.downloadStates), ["ND", "NE"])
    }

    func testVisibilityPerProfile() {
        var s = MapSettings()
        let counties = MapEngineInfo.layer(MapEngineInfo.counties)
        let warnings = MapEngineInfo.layer(MapEngineInfo.warnings)
        XCTAssertFalse(s.isVisible(counties, profile: "home"))
        XCTAssertTrue(s.isVisible(warnings, profile: "home"))
        s.setVisible(true, layer: counties.id, profile: "chase")
        XCTAssertTrue(s.isVisible(counties, profile: "chase"))
        XCTAssertFalse(s.isVisible(counties, profile: "home"))
    }

    func testPresetTurnsOnExactlyItsLayers() {
        var s = MapSettings()
        let infos = MapEngineInfo.layers + [MapLayerInfo(id: "roads.closures", title: "Closures", group: .roads, systemImage: "xmark")]
        s.apply(.winter, layers: infos, members: ["roads.closures": [MapPreset.winterID]], profile: "p")
        XCTAssertEqual(s.baseMode, .map)
        XCTAssertEqual(s.lastPreset, MapPreset.winterID)
        XCTAssertTrue(s.isVisible(MapEngineInfo.layer(MapEngineInfo.counties), profile: "p"))
        XCTAssertFalse(s.isVisible(MapEngineInfo.layer(MapEngineInfo.chasers), profile: "p"))
        XCTAssertTrue(s.isVisible(infos.last!, profile: "p"), "modules join presets through their member list")
        s.apply(.nightPhoto, layers: infos, members: [:], profile: "p")
        XCTAssertTrue(s.night)
        XCTAssertTrue(s.hillshade)
    }

    func testLenientDecodeThroughChaseSettings() throws {
        var chase = ChaseSettings()
        var m = MapSettings()
        m.imageryOpacity = 0.4
        m.baseStyle = .fiord
        chase.setModule(m)
        let data = try ChaseSettingsIO.encode(chase)
        let back = try ChaseSettingsIO.decode(data).module(MapSettings.self)
        XCTAssertEqual(back.imageryOpacity, 0.4)
        XCTAssertEqual(back.baseStyle, BaseMapStyle.fiord)

        // A partial map section (older app) fills in from the defaults.
        let partial = #"{"modules":{"map":{"night":true}}}"#.data(using: .utf8)!
        let p = try ChaseSettingsIO.decode(partial).module(MapSettings.self)
        XCTAssertTrue(p.night)
        XCTAssertEqual(p.imageryID, ImageryCatalog.usgsID)
        XCTAssertEqual(p.aheadMiles, MapSettings().aheadMiles)
    }

    func testFollowModeCycles() {
        XCTAssertEqual(MapFollowMode.off.next, .follow)
        XCTAssertEqual(MapFollowMode.follow.next, .headingUp)
        XCTAssertEqual(MapFollowMode.headingUp.next, .off)
    }

    func testManifestListsLayersAndSettings() {
        let m = MapEngineInfo.manifest
        XCTAssertEqual(m.id, MapEngineInfo.moduleID)
        XCTAssertEqual(Set(m.mapLayers.map(\.id)), Set(MapEngineInfo.layers.map(\.id)))
        XCTAssertTrue(m.mapLayers.allSatisfy { $0.id.hasPrefix("map.") })
    }
}

// MARK: - Ahead of me

final class AheadOfMeTests: XCTestCase {
    let fargo = GeoPoint(lat: 46.877, lon: -96.83)

    func testMotionFromCourseAndFromPoints() throws {
        let t = Date(timeIntervalSince1970: 1_000_000)
        let moving = [TrackPoint(time: t, lat: 46.87, lon: -96.83, speed: 25, course: 90)]
        let m = try XCTUnwrap(AheadOfMe.motion(from: moving))
        XCTAssertEqual(m.heading, 90)
        XCTAssertEqual(m.speedMPH, 55.9, accuracy: 0.2)

        // No course: bearing between points (north, ~111 m in 10 s).
        let pts = [TrackPoint(time: t, lat: 46.870, lon: -96.83), TrackPoint(time: t + 10, lat: 46.871, lon: -96.83)]
        let m2 = try XCTUnwrap(AheadOfMe.motion(from: pts))
        XCTAssertEqual(m2.heading, 0, accuracy: 1)
        XCTAssertEqual(m2.speedMPH, 24.9, accuracy: 1)

        // Parked: nothing.
        XCTAssertNil(AheadOfMe.context(from: [TrackPoint(time: t, lat: 46.87, lon: -96.83, speed: 0.3, course: 90)]))
    }

    func testPointsAheadInCorridor() {
        let ctx = AheadContext(position: fargo, heading: 90, speedMPH: 50, lookaheadMiles: 2, corridorMiles: 0.12)
        let ahead = Geo.destination(from: fargo, bearingDegrees: 90, miles: 1)
        let behind = Geo.destination(from: fargo, bearingDegrees: 270, miles: 1)
        let off = Geo.destination(from: ahead, bearingDegrees: 0, miles: 0.5)
        let far = Geo.destination(from: fargo, bearingDegrees: 90, miles: 3)
        let hits = AheadOfMe.points(["ahead", "behind", "off", "far"], ctx: ctx) { name in
            ["ahead": ahead, "behind": behind, "off": off, "far": far][name]!
        }
        XCTAssertEqual(hits.map(\.item), ["ahead"])
        XCTAssertEqual(hits.first?.miles ?? 0, 1, accuracy: 0.02)
        XCTAssertEqual(ctx.minutes(toCover: 1) ?? 0, 1.2, accuracy: 0.01)
    }

    func testFirstCrossing() throws {
        let ctx = AheadContext(position: fargo, heading: 0, speedMPH: 60, lookaheadMiles: 2)
        // An east-west line 1 mile north, and one 0.5 mile north.
        func line(_ miles: Double) -> [GeoPoint] {
            let c = Geo.destination(from: fargo, bearingDegrees: 0, miles: miles)
            return [Geo.destination(from: c, bearingDegrees: 270, miles: 1), Geo.destination(from: c, bearingDegrees: 90, miles: 1)]
        }
        let hit = try XCTUnwrap(AheadOfMe.firstCrossing([line(1), line(0.5), line(5)], ctx: ctx))
        XCTAssertEqual(hit.index, 1)
        XCTAssertEqual(hit.miles, 0.5, accuracy: 0.01)
        XCTAssertNil(AheadOfMe.firstCrossing([line(5)], ctx: ctx))
    }

    func testSpokenDistances() {
        XCTAssertEqual(AheadOfMe.spokenDistance(0.05), "just ahead")
        XCTAssertEqual(AheadOfMe.spokenDistance(0.27), "in a quarter mile")
        XCTAssertEqual(AheadOfMe.spokenDistance(0.5), "in half a mile")
        XCTAssertEqual(AheadOfMe.spokenDistance(0.74), "in three quarters of a mile")
        XCTAssertEqual(AheadOfMe.spokenDistance(1.05), "in 1 mile")
        XCTAssertEqual(AheadOfMe.spokenDistance(2.4), "in 2.5 miles")
        XCTAssertEqual(AheadOfMe.spokenDistance(3.1), "in 3 miles")
        XCTAssertFalse(AheadOfMe.spokenDistance(1.6).contains("mi."), "spoken text must not abbreviate")
    }

    func testGate() {
        var gate = DrivingAlertGate(repeatAfter: 600, spacing: 15)
        let t = Date(timeIntervalSince1970: 0)
        let a = DrivingAlert(id: "a", title: "A", spoken: "A", miles: 1, systemImage: "x", priority: 1)
        let b = DrivingAlert(id: "b", title: "B", spoken: "B", miles: 2, systemImage: "x", priority: 5)
        var n = gate.next([a, b, a], now: t, mayTalk: true)
        XCTAssertEqual(n.show?.id, "b", "most important first")
        XCTAssertEqual(n.say?.id, "b")
        n = gate.next([a, b], now: t + 1, mayTalk: true)
        XCTAssertNil(n.show, "the first banner stays up a moment")
        XCTAssertNil(n.say, "not right after another one")
        n = gate.next([a, b], now: t + 16, mayTalk: true)
        XCTAssertEqual(n.show?.id, "a", "the second one waited, it wasn't lost")
        XCTAssertEqual(n.say?.id, "a")
        n = gate.next([a, b], now: t + 60, mayTalk: true)
        XCTAssertNil(n.show)
        XCTAssertNil(n.say)
        XCTAssertEqual(gate.next([a], now: t + 700, mayTalk: true).say?.id, "a", "repeats after the quiet period")
    }

    /// Main's banners keep their 6 seconds. Only estimates (priority 0) wait until the banner before them is gone.
    func testOnlyEstimatesWaitLongerForABanner() {
        let t0 = Date(timeIntervalSince1970: 1_797_989_700)
        func alert(_ id: String, _ priority: Int) -> DrivingAlert { DrivingAlert(id: id, title: id, spoken: id, miles: 1, systemImage: "x", color: "#FFFFFF", priority: priority, speak: false, layerID: "l") }
        for (first, next, wait) in [(3, 2, 6), (3, 1, 6), (2, 1, 6), (1, 1, 6), (3, 0, 15), (1, 0, 15), (0, 0, 6), (1, 3, 1)] {
            var gate = DrivingAlertGate()
            XCTAssertEqual(gate.next([alert("a", first)], now: t0, mayTalk: false).show?.id, "a")
            let at = (1...20).first { gate.next([alert("a", first), alert("b", next)], now: t0.addingTimeInterval(Double($0)), mayTalk: false).show?.id == "b" }
            XCTAssertEqual(at, wait, "\(next) after \(first)")
        }
    }

    func testGateWaitsForWarnings() {
        var gate = DrivingAlertGate()
        let t = Date(timeIntervalSince1970: 0)
        let closed = DrivingAlert(id: "c", title: "Road closed", spoken: "Road closed", miles: 1, systemImage: "x", priority: 3)
        let quiet = DrivingAlert(id: "q", title: "Q", spoken: "Q", miles: 0.1, systemImage: "x", priority: 3, speak: false)
        let n = gate.next([closed], now: t, mayTalk: false)
        XCTAssertEqual(n.show?.id, "c")
        XCTAssertNil(n.say, "never over a warning")
        XCTAssertEqual(gate.next([closed, quiet], now: t + 5, mayTalk: true).say?.id, "c", "said once the warning is done")
        XCTAssertNil(gate.next([quiet], now: t + 60, mayTalk: true).say)
        let sign = DrivingAlert(id: "s", title: "S", spoken: "S", miles: 0.2, systemImage: "x", priority: 2)
        let second = DrivingAlert(id: "c2", title: "C", spoken: "C", miles: 1, systemImage: "x", priority: 3)
        XCTAssertNil(gate.next([sign], now: t + 8, mayTalk: true).say)
        XCTAssertEqual(gate.next([sign, second], now: t + 9, mayTalk: true).say?.id, "c2", "a safety alert doesn't wait for the spacing")
    }
}

// MARK: - County lines (the sample module)

final class CountyLinesTests: XCTestCase {
    func testBundledCountiesLookup() throws {
        let index = CountyIndex.shared
        XCTAssertGreaterThan(index.counties.count, 800)
        let cass = try XCTUnwrap(index.county(at: GeoPoint(lat: 46.877, lon: -96.83)))
        XCTAssertEqual(cass.fips, "38017")
        XCTAssertEqual(cass.state, "ND")
        XCTAssertTrue(cass.name.contains("Cass"))
        let douglas = try XCTUnwrap(index.county(at: GeoPoint(lat: 41.26, lon: -96.0)))
        XCTAssertEqual(douglas.fips, "31055")
        XCTAssertEqual(index.county(fips: "38035")?.state, "ND")
        // Every state now (spec 23): Texas and Michigan had no county lines before.
        XCTAssertGreaterThan(index.counties.count, 3100)
        XCTAssertEqual(index.county(at: GeoPoint(lat: 32.78, lon: -96.80))?.fips, "48113", "Dallas County, TX")
        XCTAssertEqual(index.county(at: GeoPoint(lat: 42.73, lon: -84.55))?.fips, "26065", "Ingham County, MI")
        XCTAssertNil(index.county(at: GeoPoint(lat: 27, lon: -88)), "Gulf of Mexico")
    }

    func testCardAndLabels() throws {
        let layer = CountyLinesLayer()
        let feature = MapFeature(properties: ["fips": "38017", "name": "Cass County", "state": "ND"], tap: GeoPoint(lat: 46.9, lon: -97),
                                 styleLayerID: "map.counties.fill")
        let card = try XCTUnwrap(layer.card(for: feature))
        XCTAssertTrue(card.title.contains("Cass"))
        XCTAssertTrue(card.actions.contains { if case .route(let r) = $0.kind { return r == "scanners:38017" } else { return false } })
        let labels = CountyIndex.shared.labelGeoJSON()
        XCTAssertGreaterThan(labels["features"]?.arrayValue?.count ?? 0, 800)
    }

    func testEnteringNextCountyAhead() throws {
        // Driving east out of Fargo toward the Red River: next is Clay County, Minnesota.
        let ctx = AheadContext(position: GeoPoint(lat: 46.877, lon: -96.83), heading: 90, speedMPH: 40, lookaheadMiles: 3)
        let alerts = CountyLinesLayer().drivingAlerts(ctx)
        let a = try XCTUnwrap(alerts.first)
        XCTAssertEqual(a.id, "map.counties.27027")
        XCTAssertTrue(a.spoken.contains("Clay County"), a.spoken)
        XCTAssertTrue(a.spoken.contains("Minnesota"), a.spoken)
        XCTAssertFalse(a.speak, "the radio already announces counties")
        XCTAssertLessThan(a.miles, 3)
        // Heading west there's no county line within a mile.
        let west = AheadContext(position: GeoPoint(lat: 46.877, lon: -96.83), heading: 270, speedMPH: 40, lookaheadMiles: 1)
        XCTAssertTrue(CountyLinesLayer().drivingAlerts(west).isEmpty)
    }

    func testSmallIndexFromData() throws {
        let geo = #"{"type":"FeatureCollection","features":[{"type":"Feature","id":1,"properties":{"fips":"00001","name":"Square County","state":"ND"},"geometry":{"type":"Polygon","coordinates":[[[-97,46],[-96,46],[-96,47],[-97,47],[-97,46]]]}}]}"#
        let index = CountyIndex(data: Data(geo.utf8))
        XCTAssertEqual(index.county(at: GeoPoint(lat: 46.5, lon: -96.5))?.name, "Square County")
        XCTAssertNil(index.county(at: GeoPoint(lat: 45.5, lon: -96.5)))
    }
}

// MARK: - PMTiles

enum PMTilesFixture {
    static func header(minLon: Double = -104, minLat: Double = 42.5, maxLon: Double = -96.4, maxLat: Double = 49,
                       tileType: UInt8 = 1, tileCompression: UInt8 = 2, internalCompression: UInt8 = 2,
                       minZoom: UInt8 = 0, maxZoom: UInt8 = 14, version: UInt8 = 3) -> Data {
        var b = [UInt8](repeating: 0, count: 127)
        b.replaceSubrange(0..<7, with: Array("PMTiles".utf8))
        b[7] = version
        func put64(_ v: UInt64, _ o: Int) { for i in 0..<8 { b[o + i] = UInt8((v >> (8 * UInt64(i))) & 0xFF) } }
        func put32(_ v: Double, _ o: Int) {
            let u = UInt32(bitPattern: Int32((v * 10_000_000).rounded()))
            for i in 0..<4 { b[o + i] = UInt8((u >> (8 * UInt32(i))) & 0xFF) }
        }
        put64(127, 8); put64(40, 16); put64(167, 24); put64(10, 32); put64(500, 56); put64(9999, 64); put64(42, 72)
        b[96] = 1; b[97] = internalCompression; b[98] = tileCompression; b[99] = tileType; b[100] = minZoom; b[101] = maxZoom
        put32(minLon, 102); put32(minLat, 106); put32(maxLon, 110); put32(maxLat, 114)
        b[118] = 6; put32((minLon + maxLon) / 2, 119); put32((minLat + maxLat) / 2, 123)
        return Data(b) + Data([1, 2, 3])
    }
}

final class PMTilesTests: XCTestCase {
    func testParsesHeader() throws {
        let h = try PMTilesHeader(data: PMTilesFixture.header())
        XCTAssertEqual(h.version, 3)
        XCTAssertEqual(h.rootDirectoryOffset, 127)
        XCTAssertEqual(h.tileDataLength, 9999)
        XCTAssertEqual(h.addressedTiles, 42)
        XCTAssertTrue(h.clustered)
        XCTAssertEqual(h.tileType, .mvt)
        XCTAssertTrue(h.isVector)
        XCTAssertEqual(h.tileCompression, .gzip)
        XCTAssertTrue(h.mapLibreCanRead)
        XCTAssertEqual(h.maxZoom, 14)
        XCTAssertEqual(h.minLon, -104, accuracy: 1e-6)
        XCTAssertEqual(h.maxLat, 49, accuracy: 1e-6)
        XCTAssertTrue(h.contains(lat: 46.9, lon: -96.8))
        XCTAssertFalse(h.contains(lat: 41.2, lon: -96.0))
    }

    func testRejectsBadFiles() {
        XCTAssertThrowsError(try PMTilesHeader(data: Data([1, 2, 3]))) { XCTAssertEqual($0 as? PMTilesHeader.ParseError, .tooShort) }
        var bad = PMTilesFixture.header()
        bad[0] = 0x58
        XCTAssertThrowsError(try PMTilesHeader(data: bad)) { XCTAssertEqual($0 as? PMTilesHeader.ParseError, .notPMTiles) }
        XCTAssertThrowsError(try PMTilesHeader(data: PMTilesFixture.header(version: 2))) {
            XCTAssertEqual($0 as? PMTilesHeader.ParseError, .unsupportedVersion(2))
        }
    }

    func testZstdIsNotReadable() throws {
        let h = try PMTilesHeader(data: PMTilesFixture.header(tileCompression: 4))
        XCTAssertFalse(h.mapLibreCanRead)
    }

    func testReadsFromFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hdr-\(UUID().uuidString).pmtiles")
        try PMTilesFixture.header().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try PMTilesHeader(contentsOf: url).maxZoom, 14)
    }
}

// MARK: - Downloads

final class DownloadPlannerTests: XCTestCase {
    private func manifest() throws -> LayerManifest {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/manifest-basemap", withExtension: "json"))
        return try LayerManifest.decode(Data(contentsOf: url))
    }

    func testDecodeIgnoresUnknownFields() throws {
        let m = try manifest()
        XCTAssertEqual(m.package, "basemap")
        XCTAssertEqual(m.files.count, 5)
        XCTAssertEqual(m.preferCombined, true)
        XCTAssertEqual(m.files.last?.coveredStates, Set(ChaseRegion.states.map(\.id)))
    }

    func testRefusesOtherFormatsAndNewerVersions() {
        let other = #"{"format":"x","version":1,"package":"p","title":"t","files":[]}"#
        XCTAssertThrowsError(try LayerManifest.decode(Data(other.utf8))) { XCTAssertEqual($0 as? LayerManifest.ReadError, .notAManifest) }
        let newer = #"{"format":"ultimate-chase-layers","version":99,"package":"p","title":"t","files":[]}"#
        XCTAssertThrowsError(try LayerManifest.decode(Data(newer.utf8))) { XCTAssertEqual($0 as? LayerManifest.ReadError, .newerVersion(99)) }
        XCTAssertThrowsError(try LayerManifest.decode(Data("nope".utf8)))
    }

    func testPreferCombinedPicksSmallestSuperset() throws {
        let m = try manifest()
        XCTAssertEqual(DownloadPlanner.plan(manifest: m, states: ["ND", "SD"], installed: []).map(\.entry.name), ["basemap-north.pmtiles"])
        XCTAssertEqual(DownloadPlanner.plan(manifest: m, states: ["ND", "NE"], installed: []).map(\.entry.name), ["basemap-chase.pmtiles"])
        XCTAssertEqual(DownloadPlanner.plan(manifest: m, states: ["nd"], installed: []).map(\.entry.name), ["basemap-nd.pmtiles"])
        XCTAssertTrue(DownloadPlanner.plan(manifest: m, states: [], installed: []).isEmpty)
    }

    func testSinglesWithCombinedFallback() throws {
        var m = try manifest()
        m.preferCombined = false
        let plan = DownloadPlanner.plan(manifest: m, states: ["ND", "NE", "KS"], installed: [])
        XCTAssertEqual(plan.map(\.entry.name), ["basemap-nd.pmtiles", "basemap-ne.pmtiles", "basemap-chase.pmtiles"],
                       "KS only comes in the six-state file")
        XCTAssertEqual(plan.first?.url.absoluteString,
                       "https://github.com/Brownie-5596/UltimateStormChasingApp/releases/download/layers-basemap/basemap-nd.pmtiles")
    }

    func testStatusesAndBytes() throws {
        let m = try manifest()
        let installed = [
            InstalledFile(package: "basemap", name: "basemap-nd.pmtiles", version: "2026-12-01", bytes: 100),
            InstalledFile(package: "basemap", name: "basemap-ne.pmtiles", version: "2026-01-01", bytes: 120),
        ]
        var single = m
        single.preferCombined = false
        let plan = DownloadPlanner.plan(manifest: single, states: ["ND", "NE", "SD"], installed: installed)
        let status = Dictionary(uniqueKeysWithValues: plan.map { ($0.entry.name, $0.status) })
        XCTAssertEqual(status["basemap-nd.pmtiles"], .upToDate)
        XCTAssertEqual(status["basemap-ne.pmtiles"], .updateAvailable)
        XCTAssertEqual(status["basemap-sd.pmtiles"], .notDownloaded)
        XCTAssertEqual(DownloadPlanner.bytesToDownload(plan), 210)
        XCTAssertEqual(m.files.last?.versionTag(manifest: m), "v7", "a file's own version wins")
    }

    func testSafeNames() {
        XCTAssertTrue(DownloadPlanner.isSafeName("roads-nd.pmtiles"))
        XCTAssertFalse(DownloadPlanner.isSafeName("../roads.pmtiles"))
        XCTAssertFalse(DownloadPlanner.isSafeName("a/b.pmtiles"))
        XCTAssertFalse(DownloadPlanner.isSafeName(".hidden.pmtiles"))
        XCTAssertFalse(DownloadPlanner.isSafeName("run.sh"))
    }

    func testTileMath() {
        XCTAssertEqual(TileMath.tile(lat: 0, lon: 0, zoom: 1).x, 1)
        XCTAssertEqual(TileMath.tileCount(south: 0, west: 0, north: 0, east: 0, minZoom: 0, maxZoom: 3), 4)
        // A 20-mile box around Grand Forks: a few hundred tiles to z14.
        let n = TileMath.tileCount(south: 47.78, west: -97.25, north: 48.07, east: -96.82, minZoom: 10, maxZoom: 14)
        XCTAssertGreaterThan(n, 200)
        XCTAssertLessThan(n, 2000)
        let z = TileMath.deepestZoom(south: 47.78, west: -97.25, north: 48.07, east: -96.82, minZoom: 10, maxZoom: 18, limitBytes: 50_000_000)
        XCTAssertNotNil(z)
        XCTAssertLessThan(z!, 18)
    }
}

// MARK: - Weather layers

final class WeatherLayerTests: XCTestCase {
    func testWarningsGeoJSONFiltersOutOfRange() throws {
        let ring = [GeoPoint(lat: 46, lon: -97), GeoPoint(lat: 46, lon: -96), GeoPoint(lat: 47, lon: -96)]
        let near = MapAlert(id: "a", event: "Tornado Warning", title: "Tornado Warning", shape: GeoShape(ring: ring), inRange: true, priority: 9)
        let far = MapAlert(id: "b", event: "Flood Advisory", title: "Flood Advisory", shape: GeoShape(ring: ring), inRange: false)
        let none = MapAlert(id: "c", event: "Wind Advisory", title: "Wind Advisory", shape: nil)
        let only = WarningsLayer.geoJSON([near, far, none], showOutOfRange: false).value
        XCTAssertEqual(only["features"]?.arrayValue?.count, 1)
        let all = WarningsLayer.geoJSON([near, far, none], showOutOfRange: true).value
        XCTAssertEqual(all["features"]?.arrayValue?.count, 2)
        let first = try XCTUnwrap(all["features"]?.arrayValue?.first)
        XCTAssertEqual(first["geometry"]?["type"]?.stringValue, "Polygon")
        let coords = first["geometry"]?["coordinates"]?.arrayValue?.first?.arrayValue
        XCTAssertEqual(coords?.count, 4, "rings are closed")
        XCTAssertEqual(first["properties"]?["color"]?.stringValue, MapColors.event("Tornado Warning"))
    }

    func testAlertCardAndStormRelative() {
        let ring = [GeoPoint(lat: 46, lon: -97), GeoPoint(lat: 46, lon: -96), GeoPoint(lat: 47, lon: -96)]
        let warn = MapAlert(id: "w", event: "Severe Thunderstorm Warning", title: "Svr", shape: GeoShape(ring: ring),
                            distanceMiles: 12.4, bearing: 315, priority: 7)
        let path = MapAlert(id: "p", event: "Tornado Warning", title: "Tor", shape: GeoShape(ring: ring), distanceMiles: 20, bearing: 225,
                            inPath: true, etaMinutes: 18, priority: 9)
        let card = WarningsLayer.card(for: warn)
        XCTAssertTrue(card.rows.contains { $0.value.contains("12 mi NW") }, "\(card.rows)")
        XCTAssertTrue(card.actions.contains { if case .route(let r) = $0.kind { return r == "alert:w" } else { return false } })
        XCTAssertEqual(StormRelative.target([warn, path])?.id, "p")
        XCTAssertEqual(StormRelative.target([warn])?.id, "w")
        let text = StormRelative.describe(path)
        XCTAssertTrue(text.contains("20 miles southwest of you"), text)
        XCTAssertTrue(text.contains("18 minutes"), text)
        XCTAssertNil(StormRelative.target([]))
    }

    func testReportsAndMDs() throws {
        let now = Date()
        let r = StormReport(id: "r1", source: .nwsLSR, category: .hail, typeText: "Hail", magnitude: 1.75, unit: "in",
                            place: "3 N Fargo", county: "Cass", state: "ND", point: GeoPoint(lat: 46.9, lon: -96.8), eventTime: now)
        let g = ReportsLayer.geoJSON([r]).value
        let f = try XCTUnwrap(g["features"]?.arrayValue?.first)
        XCTAssertEqual(f["geometry"]?["type"]?.stringValue, "Point")
        XCTAssertEqual(f["properties"]?["icon"]?.stringValue, "map-report-hail")
        let card = ReportsLayer.card(for: r)
        XCTAssertTrue(card.actions.contains { if case .directions = $0.kind { return true } else { return false } })
        // Winter reports say what they are, how much and how long ago.
        let ice = StormReport(id: "r2", source: .nwsLSR, category: .snow, typeText: "freezing rain", magnitude: 0.25, unit: "inch",
                              point: GeoPoint(lat: 46.9, lon: -96.8), eventTime: now.addingTimeInterval(-40 * 60))
        XCTAssertEqual(ReportsLayer.geoJSON([ice]).value["features"]?.arrayValue?.first?["properties"]?["label"]?.stringValue, "Freezing rain, 0.25 in")
        XCTAssertEqual(ReportsLayer.geoJSON([ice], now: now.addingTimeInterval(4 * 3600)).value["features"]?.arrayValue?.count, 0)
        let iceCard = ReportsLayer.card(for: ice, now: now)
        XCTAssertEqual(iceCard.title, "Freezing rain, 0.25 in")
        XCTAssertTrue(iceCard.rows[0].value.hasSuffix("(40 min ago)"), iceCard.rows[0].value)
        XCTAssertTrue(iceCard.rows.contains { $0.value == "0.25 in" })

        let mdJSON = """
        {"id":"md1","number":1234,"issued":\(now.timeIntervalSinceReferenceDate - 3600),"areasAffected":"eastern ND","concerning":"Severe potential",
         "summary":"Storms.","discussion":"Text","polygon":[{"lat":46,"lon":-98},{"lat":46,"lon":-96},{"lat":48,"lon":-96},{"lat":48,"lon":-98}],"rawText":""}
        """
        let md = try JSONDecoder().decode(MesoscaleDiscussion.self, from: Data(mdJSON.utf8))
        var old = md
        old.id = "md0"
        old.issued = now.addingTimeInterval(-5 * 3600)
        let mds = MDLayer.geoJSON([md, old], now: now).value["features"]?.arrayValue ?? []
        let lines = mds.filter { $0["geometry"]?["type"]?.stringValue == "LineString" }
        XCTAssertEqual(lines.count, 1, "MDs older than 4 hours are hidden")
        XCTAssertEqual(mds.count, 2, "one outline and one label point")
        XCTAssertEqual(MDLayer.card(for: md).title.contains("1234"), true)
    }

    func testAreaLayer() {
        var loc = LocationSettings()
        loc.areaMode = .radius
        loc.radiusMiles = 30
        let ref = GeoPoint(lat: 46.9, lon: -96.8)
        let circle = AreaLayer.geoJSON(location: loc, reference: ref).value["features"]?.arrayValue ?? []
        XCTAssertFalse(circle.isEmpty)
        XCTAssertTrue(AreaLayer.geoJSON(location: loc, reference: nil).value["features"]?.arrayValue?.isEmpty ?? true)
    }

    func testChaserCard() throws {
        let f = MapFeature(properties: ["kind": "followed", "name": "Someone", "chaserID": "c1"], tap: GeoPoint(lat: 1, lon: 1),
                           styleLayerID: "map.chasers.followed")
        let card = try XCTUnwrap(ChasersLayer().card(for: f))
        XCTAssertTrue(card.actions.contains { if case .route(let r) = $0.kind { return r == "chaser:c1" } else { return false } })
    }
}

// MARK: - The published download-test files (tools/layers-test)

final class PublishedTestFilesTests: XCTestCase {
    private var folder: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("tools/layers-test")
    }

    func testManifestAndFilesMatch() throws {
        let manifest = try LayerManifest.decode(Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        XCTAssertEqual(manifest.package, LayerPackage.test.id)
        let plan = DownloadPlanner.plan(manifest: manifest, states: Set(MapSettings().downloadStates), installed: [])
        XCTAssertEqual(Set(plan.map(\.entry.name)), ["test-nd.pmtiles", "test-ne.pmtiles"])
        for entry in manifest.files {
            XCTAssertTrue(DownloadPlanner.isSafeName(entry.name))
            let url = folder.appendingPathComponent(entry.name)
            let data = try Data(contentsOf: url)
            XCTAssertEqual(Int64(data.count), entry.bytes, entry.name)
            let header = try PMTilesHeader(contentsOf: url)
            XCTAssertTrue(header.isVector)
            XCTAssertTrue(header.mapLibreCanRead, "tiles must be gzip or uncompressed")
            XCTAssertEqual(header.maxZoom, entry.maxzoom)
            if let b = entry.bounds {
                XCTAssertTrue(header.contains(lat: (b[1] + b[3]) / 2, lon: (b[0] + b[2]) / 2))
            }
        }
        XCTAssertEqual(LayerReleases.manifestURL("test").absoluteString,
                       "https://github.com/Brownie-5596/UltimateStormChasingApp/releases/download/layers-test/manifest.json")
    }
}
