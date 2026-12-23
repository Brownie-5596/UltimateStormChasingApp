import XCTest
import ChaseKit
import StormRadioCore
import MapCore
@testable import RoadsCore

final class AheadIndexTests: XCTestCase {
    /// A small index like data/pipelines/roads/ahead.py writes: a northbound stop sign 0.5 mi north of the start,
    /// a railroad crossing (both ways) 0.3 mi north, pavement ending 1 mi north, and an eastbound-only stop.
    static func sample() -> Data {
        let start = (lat: 47.0, lon: -97.0)
        let pts: [(Double, Double)] = [(start.lat + 0.5 / 69.05, start.lon), (start.lat + 0.3 / 69.05, start.lon),
                                       (start.lat + 1.0 / 69.05, start.lon), (start.lat + 0.4 / 69.05, start.lon)]
        var lat: [Int] = [], lon: [Int] = []
        var prev = (0, 0)
        for p in pts {
            let a = Int((p.0 * 1e5).rounded()), b = Int((p.1 * 1e5).rounded())
            lat.append(a - prev.0); lon.append(b - prev.1)
            prev = (a, b)
        }
        let obj: [String: Any] = [
            "format": "ultimate-chase-roads-ahead", "version": 1, "state": "ND", "dataVersion": "2026-12-01",
            "kinds": ["stop", "rail", "pavement_ends"], "strings": ["County Road 17", "BNSF"],
            "lat": lat, "lon": lon,
            "kind": [0, 1, 2, 0], "bearing": [0, -1, 0, 90],
            "flags": [AheadItem.pavedApproach, AheadItem.bothWays | AheadItem.busy | (3 << 5), 0, 0],
            "value": [4, 30, 1, 4], "text": [0, 1, -1, 0],
        ]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    func testDecodes() throws {
        let idx = try AheadIndex(data: Self.sample())
        XCTAssertEqual(idx.count, 4)
        XCTAssertEqual(idx.state, "ND")
        let first = try XCTUnwrap(idx.item(0))
        XCTAssertEqual(first.kind, .stop)
        XCTAssertEqual(first.text, "County Road 17")
        XCTAssertEqual(first.bearing, 0)
        let rail = try XCTUnwrap(idx.item(1))
        XCTAssertNil(rail.bearing)
        XCTAssertEqual(rail.railWarning, 3)
        XCTAssertEqual(idx.item(2)?.nextClass, .gravel)
        XCTAssertNil(idx.item(2)?.text)
    }

    func testRejectsOtherFiles() {
        XCTAssertThrowsError(try AheadIndex(data: Data("{\"format\":\"x\"}".utf8))) { XCTAssertEqual($0 as? AheadIndex.ReadError, .notAnIndex) }
        XCTAssertThrowsError(try AheadIndex(data: Data("{\"format\":\"ultimate-chase-roads-ahead\",\"version\":9}".utf8))) {
            XCTAssertEqual($0 as? AheadIndex.ReadError, .newerVersion(9))
        }
        XCTAssertThrowsError(try AheadIndex(data: Data("nope".utf8)))
    }

    func testAheadRespectsDirection() throws {
        let idx = try AheadIndex(data: Self.sample())
        let north = AheadContext(position: GeoPoint(lat: 47.0, lon: -97.0), heading: 0, speedMPH: 50)
        let hits = idx.ahead(north, miles: 1.5)
        XCTAssertEqual(hits.map(\.item.kind), [.rail, .stop, .pavementEnds])   // not the eastbound stop
        XCTAssertEqual(hits[0].miles, 0.3, accuracy: 0.02)
        let south = AheadContext(position: GeoPoint(lat: 47.0 + 1.2 / 69.05, lon: -97.0), heading: 180, speedMPH: 50)
        XCTAssertEqual(idx.ahead(south, miles: 1.5).map(\.item.kind), [.rail])  // only the both-ways crossing
    }

    func testStoreAlertsNearestPerKind() throws {
        let store = RoadsAheadStore()
        store.set(try AheadIndex(data: Self.sample()), for: "ND")
        let ctx = AheadContext(position: GeoPoint(lat: 47.0, lon: -97.0), heading: 0, speedMPH: 50)
        let alerts = store.alerts(ctx, kinds: Set(RoadAlertKind.allCases), layerID: "roads.surface")
        // Rail (0.75 mi) and stop (0.75 mi) and pavement ends (1 mi) all fit their default distances.
        XCTAssertEqual(alerts.count, 3)
        XCTAssertTrue(alerts[0].title.hasPrefix("Railroad crossing"))
        XCTAssertTrue(alerts[0].spoken.contains("gates"))
        XCTAssertTrue(alerts[0].spoken.contains("busy"))
        // Switching the stop alert off removes it.
        var s = RoadsSettings.defaults
        s.setAlert(.stop, RoadAlertSetting(on: false, miles: 1))
        store.settings = s
        XCTAssertFalse(store.alerts(ctx, kinds: [.stop], layerID: "x").contains { $0.title.contains("Stop") })
        // Too slow for intersection alerts.
        store.settings = .defaults
        let slow = AheadContext(position: ctx.position, heading: 0, speedMPH: 20)
        XCTAssertTrue(store.alerts(slow, kinds: [.stop], layerID: "x").isEmpty)
    }

    func testLoadFromFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let good = dir.appendingPathComponent("roads-nd-ahead.json")
        let bad = dir.appendingPathComponent("roads-ne-ahead.json")
        try Self.sample().write(to: good)
        try Data("{}".utf8).write(to: bad)
        let store = RoadsAheadStore()
        let problems = store.load([good, bad])
        XCTAssertEqual(store.states, ["ND"])
        XCTAssertNotNil(problems["roads-ne-ahead.json"])
        XCTAssertEqual(RoadsAheadStore.state(fromName: "roads-ne-ahead.json"), "NE")
        XCTAssertTrue(RoadsAheadStore.isAheadFile("roads-ne-ahead.json"))
        XCTAssertFalse(RoadsAheadStore.isAheadFile("roads-ne.pmtiles"))
    }
}

final class WordingTests: XCTestCase {
    func item(_ kind: AheadItem.Kind, flags: Int = 0, value: Int = 0, text: String? = nil) -> AheadItem {
        AheadItem(kind: kind, point: GeoPoint(lat: 47, lon: -97), bearing: 0, flags: flags, value: value, text: text)
    }

    func testSpokenNames() {
        XCTAssertEqual(RoadsWording.spokenName("ND 18"), "N D 18")
        XCTAssertEqual(RoadsWording.spokenName("CR 5"), "county road 5")
        XCTAssertEqual(RoadsWording.spokenName("I 29"), "Interstate 29")
        XCTAssertEqual(RoadsWording.spokenName("13th St NE (CR 17)"), "13th Street northeast")
        XCTAssertEqual(RoadsWording.spokenName("US 2"), "U S 2")
    }

    func testNoURLsOrSymbolsSpoken() {
        let s = RoadsSettings.defaults
        for kind in AheadItem.Kind.allCases {
            let a = RoadsWording.alert(item(kind, flags: AheadItem.pavedApproach, value: 1, text: "CR 5"), miles: 0.5,
                                       speedMPH: 55, settings: s)
            guard let a else { continue }
            XCTAssertFalse(a.spoken.contains("http"), a.spoken)
            XCTAssertFalse(a.spoken.contains("·"), a.spoken)
            XCTAssertFalse(a.spoken.contains(" CR "), a.spoken)
        }
    }

    func testUncontrolledGravelOnlyNeedsSetting() {
        var s = RoadsSettings.defaults
        XCTAssertNil(RoadsWording.alert(item(.uncontrolled), miles: 0.4, speedMPH: 50, settings: s))
        XCTAssertNotNil(RoadsWording.alert(item(.uncontrolled, flags: AheadItem.pavedCross), miles: 0.4, speedMPH: 50, settings: s))
        s.uncontrolledOnGravel = true
        XCTAssertNotNil(RoadsWording.alert(item(.uncontrolled), miles: 0.4, speedMPH: 50, settings: s))
    }

    func testAssumedStops() {
        var s = RoadsSettings.defaults
        let a = RoadsWording.alert(item(.stopAssumed, text: "CR 5"), miles: 0.5, speedMPH: 50, settings: s)
        XCTAssertEqual(a?.title.hasPrefix("Probable stop sign"), true)
        s.assumedStops = false
        XCTAssertNil(RoadsWording.alert(item(.stopAssumed), miles: 0.5, speedMPH: 50, settings: s))
    }

    func testDeadEndRoadLength() {
        let a = RoadsWording.alert(item(.deadEndRoad, value: 1609), miles: 0.2, speedMPH: 40, settings: .defaults)
        XCTAssertEqual(a?.spoken, "The road straight ahead is a dead end, 1 mile long")
    }

    func testPavementEndsSaysNextSurface() {
        let a = RoadsWording.alert(item(.pavementEnds, value: 2), miles: 0.5, speedMPH: 50, settings: .defaults)
        XCTAssertTrue(a?.spoken.contains(RoadClass.dirt.spoken) == true)
    }
}

final class SettingsTests: XCTestCase {
    func testMergesOntoDefaults() throws {
        let partial = try JSONDecoder().decode(JSONValue.self, from: Data(#"{"intersectionMinMPH": 45, "alerts": {"stop": {"on": false, "miles": 1}}}"#.utf8))
        let chase = ChaseSettings(modules: ["roads": partial])
        let s = chase.module(RoadsSettings.self)
        XCTAssertEqual(s.intersectionMinMPH, 45)
        XCTAssertFalse(s.alert(.stop).on)
        XCTAssertEqual(s.alert(.railroad).miles, RoadAlertKind.railroad.defaultMiles)
        XCTAssertTrue(s.assumedStops)
        XCTAssertEqual(s.busyTrainsPerDay, 20)
    }

    func testFarthest() {
        var s = RoadsSettings.defaults
        XCTAssertEqual(s.farthestMiles, 2)
        s.setAlert(.closed, RoadAlertSetting(on: false, miles: 2))
        XCTAssertEqual(s.farthestMiles, 1)
    }

    func testSpeedDefaults() {
        XCTAssertEqual(SpeedDefaults.mph(state: "NE", surface: .gravel), 50)
        XCTAssertEqual(SpeedDefaults.mph(state: "NE", surface: .paved), 55)
        XCTAssertEqual(SpeedDefaults.mph(state: "ND", surface: .gravel), 55)
        XCTAssertNil(SpeedDefaults.mph(state: "ZZ", surface: .gravel))
    }
}

final class CorrectionsTests: XCTestCase {
    func testFixRouteRoundTrip() throws {
        let r = RoadFixRequest(point: GeoPoint(lat: 47.9, lon: -97.1), wayID: 123456789012, edgeID: 42, mapClass: .gravel,
                               name: "13th St & Main", state: "ND")
        XCTAssertTrue(r.route.hasPrefix("roads:fix?"))
        let back = try XCTUnwrap(RoadFixRequest(routeID: r.routeID))
        XCTAssertEqual(back, RoadFixRequest(point: GeoPoint(lat: 47.9, lon: -97.1), wayID: 123456789012, edgeID: 42,
                                            mapClass: .gravel, name: "13th St & Main", state: "ND"))
        XCTAssertNil(RoadFixRequest(routeID: "other?lat=1&lon=2"))
    }

    func testStoreSavesAndExports() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let store = RoadCorrectionStore(url: url)
        store.add(RoadCorrection(point: GeoPoint(lat: 47, lon: -97), kind: .gravel, wayID: 5, edgeID: 9, roadName: "CR 5",
                                 mapClass: .paved, state: "ND"))
        store.add(RoadCorrection(point: GeoPoint(lat: 47.1, lon: -97), kind: .closed, roadName: "CR 6"))
        store.add(RoadCorrection(point: GeoPoint(lat: 47.2, lon: -97), kind: .paved, source: .sensor, accepted: false))
        XCTAssertEqual(store.suggestions.count, 1)
        XCTAssertEqual(store.marks.count, 2)
        XCTAssertEqual(store.overrides().count, 1)
        XCTAssertEqual(store.aheadItems().map(\.kind), [.closed])

        let reread = RoadCorrectionStore(url: url)
        XCTAssertEqual(reread.all.count, 3)
        reread.accept(reread.suggestions[0].id, as: .gravel)
        XCTAssertEqual(reread.suggestions.count, 0)

        let data = store.exportGeoJSON()
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(obj["type"] as? String, "FeatureCollection")
        let features = try XCTUnwrap(obj["features"] as? [[String: Any]])
        XCTAssertEqual(features.count, 2)   // suggestions are not exported
        let props = features.compactMap { $0["properties"] as? [String: Any] }
        XCTAssertTrue(props.contains { $0["kind"] as? String == "gravel" && ($0["way"] as? NSNumber)?.intValue == 5 && $0["was"] as? String == "paved" })
        try? FileManager.default.removeItem(at: url)
    }

    func testCorrectionsLayerWarnsOnYourClosedRoad() {
        let mark = AheadItem(kind: .closed, point: GeoPoint(lat: 47 + 0.5 / 69.05, lon: -97), bearing: nil, flags: AheadItem.bothWays,
                             text: "CR 6")
        let layer = RoadCorrectionsLayer(store: RoadsAheadStore(), marks: { [mark] })
        let a = layer.drivingAlerts(AheadContext(position: GeoPoint(lat: 47, lon: -97), heading: 0, speedMPH: 50))
        XCTAssertEqual(a.count, 1)
        XCTAssertTrue(a[0].title.hasPrefix("Your mark: Road closed"))
    }
}

final class DrivenRoadsTests: XCTestCase {
    func points(_ start: Date, count: Int, lat0: Double = 47, step: Double = 0.001, every: Double = 5) -> [TrackPoint] {
        (0..<count).map { i in
            TrackPoint(time: start.addingTimeInterval(Double(i) * every), lat: lat0 + Double(i) * step, lon: -97, speed: 25)
        }
    }

    func testSplitsAtGaps() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        let a = points(t, count: 10)
        let b = points(t.addingTimeInterval(3600), count: 10, lat0: 47.5)
        let lines = DrivenRoads.lines(from: a + b)
        XCTAssertEqual(lines.count, 2)
        // A straight line simplifies to its two ends.
        XCTAssertEqual(lines[0].count, 2)
    }

    func testSimplifyKeepsCorners() {
        let pts = [GeoPoint(lat: 47, lon: -97), GeoPoint(lat: 47.01, lon: -97), GeoPoint(lat: 47.01, lon: -96.99),
                   GeoPoint(lat: 47.010001, lon: -96.98)]
        XCTAssertEqual(DrivenRoads.simplify(pts, toleranceMeters: 12).count, 3)
    }

    func testAgeGroups() {
        let now = DrivenRoads.dayFormatter.date(from: "2026-06-15")!.addingTimeInterval(3600)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "2026-06-15", now: now), 0)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "2026-06-12", now: now), 1)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "2026-05-30", now: now), 2)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "2025-12-01", now: now), 3)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "2020-01-01", now: now), 4)
        XCTAssertEqual(DrivenRoads.ageGroup(day: "junk", now: now), 4)
    }

    func testStoreUpdates() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        let store = DrivenRoadsStore(url: url)
        let t = DrivenRoads.dayFormatter.date(from: "2026-06-15")!.addingTimeInterval(3600)
        XCTAssertTrue(store.update(trackDays: ["2026-06-15"], now: t) { _ in self.points(t, count: 20) })
        XCTAssertFalse(store.update(trackDays: ["2026-06-15"], now: t) { _ in self.points(t, count: 20) })
        XCTAssertEqual(store.totalMiles, 19 * 0.001 * 69.05, accuracy: 0.1)
        XCTAssertEqual(DrivenRoadsStore(url: url).dayNames, ["2026-06-15"])
        let gj = String(decoding: store.geoJSON(now: t).data, as: UTF8.self)
        XCTAssertTrue(gj.contains("\"age\":0"), gj)
        store.clear()
        XCTAssertEqual(store.dayNames, [])
        try? FileManager.default.removeItem(at: url)
    }
}

final class SurfaceSensorTests: XCTestCase {
    func run(sd: Double, speed: Double, seconds: Double, sensitivity: Double = 1) -> [VibrationClassifier.Window] {
        var c = VibrationClassifier(sensitivity: sensitivity)
        var out: [VibrationClassifier.Window] = []
        let t0 = Date(timeIntervalSince1970: 0)
        var lat = 47.0
        for i in 0..<Int(seconds * 50) {
            let g = (i % 2 == 0 ? 1.0 : -1.0) * sd
            lat += speed / 3600 / 50 / 69.05
            if let w = c.add(time: t0.addingTimeInterval(Double(i) / 50), verticalG: g, point: GeoPoint(lat: lat, lon: -97), speedMPH: speed) {
                out.append(w)
            }
        }
        return out
    }

    func testClassifies() {
        XCTAssertEqual(run(sd: 0.02, speed: 55, seconds: 9).compactMap(\.guess), [.paved, .paved])
        XCTAssertEqual(run(sd: 0.2, speed: 45, seconds: 9).compactMap(\.guess), [.gravel, .gravel])
        XCTAssertTrue(run(sd: 0.2, speed: 10, seconds: 9).allSatisfy { $0.guess == nil })   // too slow
        XCTAssertTrue(run(sd: 0.07, speed: 45, seconds: 9).allSatisfy { $0.guess == nil })  // in between
    }

    func testStretches() {
        var s = SurfaceStretcher()
        var done: [SurfaceStretcher.Stretch] = []
        for w in run(sd: 0.2, speed: 45, seconds: 80) { if let d = s.add(w) { done.append(d) } }
        for w in run(sd: 0.02, speed: 45, seconds: 8) { if let d = s.add(w) { done.append(d) } }
        if let d = s.finish() { done.append(d) }
        XCTAssertEqual(done.count, 1)
        XCTAssertEqual(done[0].guess, .gravel)
        XCTAssertGreaterThan(done[0].miles, 0.4)
    }
}

final class LayerTests: XCTestCase {
    func env() -> MapEnvironment {
        let nd = OfflineLayerFile(module: "roads", name: "roads-nd.pmtiles", url: URL(fileURLWithPath: "/x/roads-nd.pmtiles"), region: "ND")
        let ne = OfflineLayerFile(module: "roads", name: "roads-ne.pmtiles", url: URL(fileURLWithPath: "/x/roads-ne.pmtiles"), region: "NE")
        return MapEnvironment(files: ["roads": [nd, ne]])
    }

    var all: [any MapLayerModule] {
        let fixes: () -> [(edge: Int, way: Int64, cls: RoadClass)] = { [(edge: 3, way: 99, cls: .gravel)] }
        return [RoadSurfaceLayer(store: RoadsAheadStore(), overrides: fixes), RoadIntersectionsLayer(store: RoadsAheadStore()),
                RailroadsLayer(store: RoadsAheadStore()), BridgesLayer(), RiversLayer(), SpeedLimitsLayer(), DrivenRoadsLayer(),
                RoadCorrectionsLayer(store: RoadsAheadStore())]
    }

    func testEveryLayerIsDeclaredAndComposesCleanly() {
        let ids = Set(RoadsInfo.manifest.mapLayers.map(\.id))
        XCTAssertEqual(Set(all.map(\.info.id)), ids)
        let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .hybrid), layers: all.map { ComposerLayer($0, visible: true) },
                                         env: env(), baseStyle: .object([:]))
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.styleLayers[RoadsInfo.surface]?.contains("roads.surface.line.nd"), true)
        XCTAssertEqual(c.styleLayers[RoadsInfo.surface]?.contains("roads.surface.fixed.ne"), true)
        XCTAssertTrue(c.liveSources.contains(DrivenRoadsLayer.source))
        XCTAssertTrue(c.json.contains("pmtiles://file:///x/roads-ne.pmtiles"))
        for img in all.flatMap(\.images) { XCTAssertTrue(img.name.hasPrefix("roads."), img.name) }
    }

    func testNoFilesNoPMTilesLayers() {
        let c = MapStyleComposer.compose(options: MapStyleOptions(baseMode: .map), layers: all.map { ComposerLayer($0, visible: true) },
                                         env: MapEnvironment(), baseStyle: .object([:]))
        XCTAssertEqual(c.problems, [])
        XCTAssertEqual(c.styleLayers[RoadsInfo.surface] ?? [], [])
    }

    func testCards() {
        let road = MapFeature(properties: ["c": "gravel", "nm": "CR 5", "osm": 99, "src": "dot", "conf": 3, "spdd": 55,
                                           "spdl": "NDCC 39-09-02"],
                              featureID: "3", tap: GeoPoint(lat: 47, lon: -97), styleLayerID: "roads.surface.hit.nd")
        let card = RoadSurfaceLayer(store: RoadsAheadStore()).card(for: road)
        XCTAssertNotNil(card)
        XCTAssertTrue(card?.actions.contains { if case .route(let r) = $0.kind { return r.hasPrefix("roads:fix?") } else { return false } } == true)
        let junction = MapFeature(properties: ["kind": "stop_assumed"], tap: GeoPoint(lat: 47, lon: -97),
                                  styleLayerID: "roads.intersections.points.nd")
        XCTAssertNotNil(RoadIntersectionsLayer(store: RoadsAheadStore()).card(for: junction))
        let crossing = MapFeature(properties: ["warn": 3, "trains": 40, "road": "CR 5", "rr": "BNSF"], tap: GeoPoint(lat: 47, lon: -97),
                                  styleLayerID: "roads.railroads.crossings.chase")
        XCTAssertEqual(RoadsStyle.template(crossing.styleLayerID), "roads.railroads.crossings")
        XCTAssertNotNil(RailroadsLayer(store: RoadsAheadStore()).card(for: crossing))
    }
}

final class SurfaceIndexTests: XCTestCase {
    /// One gravel section road along 47.5 N from 97.0 W to 96.9 W, one unknown road along 47.6 N.
    static func sample() -> Data {
        let pts: [(Double, Double)] = [(47.5, -97.0), (47.5, -96.9), (47.6, -97.0), (47.6, -96.9)]
        var lat: [Int] = [], lon: [Int] = [], prev = (0, 0)
        for p in pts {
            let a = Int((p.0 * 1e5).rounded()), b = Int((p.1 * 1e5).rounded())
            lat.append(a - prev.0); lon.append(b - prev.1); prev = (a, b)
        }
        let obj: [String: Any] = ["format": "ultimate-chase-roads-surface", "version": 1, "state": "ND", "dataVersion": "2026-12-01",
                                  "classes": ["paved", "gravel", "dirt", "trail", "minmaint", "unknown"],
                                  "cls": [1, 5], "n": [2, 2], "lat": lat, "lon": lon]
        return try! JSONSerialization.data(withJSONObject: obj)
    }

    func testNearest() throws {
        let idx = try SurfaceIndex(data: Self.sample())
        XCTAssertEqual(idx.lineCount, 2)
        XCTAssertEqual(idx.nearest(GeoPoint(lat: 47.5002, lon: -96.95))?.cls, .gravel)   // ~22 m off
        XCTAssertNil(idx.nearest(GeoPoint(lat: 47.501, lon: -96.95)))                     // ~110 m off
        XCTAssertEqual(idx.nearest(GeoPoint(lat: 47.6, lon: -96.95))?.cls, .unknown)
        XCTAssertTrue(idx.covers(GeoPoint(lat: 47.55, lon: -96.95)))
        XCTAssertFalse(idx.covers(GeoPoint(lat: 45, lon: -96.95)))
    }

    func stretch(_ guess: RoadClass, lat: Double) -> SurfaceStretcher.Stretch {
        let pts = (0..<10).map { GeoPoint(lat: lat, lon: -96.99 + Double($0) * 0.002) }
        return SurfaceStretcher.Stretch(guess: guess, points: pts, miles: 0.9, start: Date(), end: Date())
    }

    func testSuggestions() throws {
        let idx = try SurfaceIndex(data: Self.sample())
        let lookup: (GeoPoint) -> RoadClass? = { idx.nearest($0)?.cls }
        // Rough on the gravel road: the map agrees.
        XCTAssertNil(SurfaceSuggester.suggestion(for: stretch(.gravel, lat: 47.5), state: "ND", mapClass: lookup))
        // Smooth on the gravel road: suggest paved.
        let paved = SurfaceSuggester.suggestion(for: stretch(.paved, lat: 47.5), state: "ND", mapClass: lookup)
        XCTAssertEqual(paved?.kind, .paved)
        XCTAssertEqual(paved?.mapClass, .gravel)
        XCTAssertEqual(paved?.isSuggestion, true)
        // Rough where the map has no unpaved road: suggest gravel.
        XCTAssertEqual(SurfaceSuggester.suggestion(for: stretch(.gravel, lat: 47.55), state: "ND", mapClass: lookup)?.kind, .gravel)
        // Smooth on a paved road: nothing.
        XCTAssertNil(SurfaceSuggester.suggestion(for: stretch(.paved, lat: 47.55), state: "ND", mapClass: lookup))
    }
}

/// Reads real release files when ROADS_RELEASE_DIR points at a folder of them (skipped otherwise, e.g. in CI).
final class RealReleaseTests: XCTestCase {
    func testRealFilesLoad() throws {
        guard let dir = ProcessInfo.processInfo.environment["ROADS_RELEASE_DIR"] else { throw XCTSkip("ROADS_RELEASE_DIR not set") }
        let base = URL(fileURLWithPath: dir)
        let store = RoadsAheadStore()
        let t0 = Date()
        let problems = store.load(["nd", "ne"].map { base.appendingPathComponent("roads-\($0)-ahead.json") })
        XCTAssertEqual(problems, [:])
        XCTAssertEqual(store.loadSurfaces(["nd", "ne"].map { base.appendingPathComponent("roads-\($0)-surface.json") }), [:])
        print("Loaded in \(Date().timeIntervalSince(t0)) s")
        XCTAssertEqual(store.states, ["ND", "NE"])
        // Driving north on I-29 north of Grand Forks.
        var titles: [String: Int] = [:]
        let t1 = Date()
        for i in 0..<1000 {
            let ctx = AheadContext(position: GeoPoint(lat: 47.95 + Double(i) * 0.0005, lon: -97.13), heading: 0, speedMPH: 60)
            for a in store.alerts(ctx, kinds: Set(RoadAlertKind.allCases), layerID: "x") {
                titles[a.spoken, default: 0] += 1
            }
        }
        print("1000 lookups in \(Date().timeIntervalSince(t1)) s: \(titles)")
        // Driving north toward real probable stops from 0.6 mi south: each one is found.
        let nd = try XCTUnwrap(store.index("ND"))
        let stops = nd.items(minLat: 46.5, maxLat: 48.5, minLon: -100, maxLon: -97.5)
            .filter { $0.kind == .stopAssumed && $0.bearing.map { $0 < 2 || $0 > 358 } == true }.prefix(50)
        XCTAssertGreaterThan(stops.count, 10)
        var found = 0
        for s in stops {
            let start = GeoPoint(lat: s.point.lat - 0.6 / 69.05, lon: s.point.lon)
            let hits = nd.ahead(AheadContext(position: start, heading: 0, speedMPH: 55), miles: 0.75)
            if hits.contains(where: { $0.item.key == s.key }) { found += 1 }
        }
        print("found \(found) of \(stops.count) stops")
        XCTAssertEqual(found, stops.count)
        XCTAssertNotNil(store.surfaceIndex(at: GeoPoint(lat: 47.5, lon: -98)))
        XCTAssertNotNil(store.surfaceIndex(at: GeoPoint(lat: 41.3, lon: -96)))
    }
}

/// A preset turns off every layer that isn't in it, and driving alerts only work while their layer is on.
final class PresetAlertTests: XCTestCase {
    func testNoPresetTurnsOffASafetyAlert() {
        let layers: [any MapLayerModule] = [RoadSurfaceLayer(), RoadIntersectionsLayer(), RailroadsLayer(), RoadCorrectionsLayer()]
        for preset in MapPreset.all {
            var s = MapSettings()
            s.apply(preset, layers: layers.map(\.info), members: Dictionary(uniqueKeysWithValues: layers.map { ($0.info.id, $0.presets) }), profile: "p")
            for l in layers { XCTAssertTrue(s.isVisible(l.info, profile: "p"), "\(preset.title) turns off \(l.info.id)") }
        }
    }
}
