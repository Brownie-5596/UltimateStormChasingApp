import XCTest
@testable import DashboardCore
import StormRadioCore

final class SurfaceTests: XCTestCase {
    func testCurrents() throws {
        let now = utc("2026-12-12T20:30:00Z")
        let obs = try SurfaceObs.parseCurrents(try fixture("currents-nd.json"), now: now)
        XCTAssertFalse(obs.isEmpty)
        let hze = try XCTUnwrap(obs.first { $0.station == "HZE" })
        XCTAssertEqual(hze.tempF, 23)
        XCTAssertEqual(hze.gustKnots, 32)
        XCTAssertEqual(hze.windDirection, 300)
        XCTAssertEqual(hze.windMph ?? 0, 23.0, accuracy: 0.1)
        // Stale obs are dropped.
        XCTAssertTrue(try SurfaceObs.parseCurrents(try fixture("currents-nd.json"), now: utc("2026-12-14T00:00:00Z")).isEmpty)
        let near = SurfaceObs.nearest(obs, to: GeoPoint(lat: 47.3, lon: -101.6), count: 2)
        XCTAssertEqual(near.count, 2)
        XCTAssertLessThanOrEqual(near[0].miles, near[1].miles + 10)
    }

    func testNetworksWanted() {
        XCTAssertTrue(SurfaceObs.wanted("ND_ASOS"))
        XCTAssertTrue(SurfaceObs.wanted("MN_RWIS"))
        XCTAssertFalse(SurfaceObs.wanted("ND_COOP"))
        XCTAssertEqual(SurfaceObs.currentsURL(wfo: "fgf").absoluteString, "https://mesonet.agron.iastate.edu/api/1/currents.json?wfo=FGF")
    }

    func testASOSCSV() throws {
        let csv = """
        station,valid,tmpf,dwpf,sknt,gust,drct,vsby
        GFK,2026-12-12 19:53,28.00,8.00,16.00,26.00,280.00,10.00
        GFK,2026-12-12 16:53,26.00,14.00,12.00,M,280.00,9.00
        GFK,2026-12-12 17:53,27.00,12.00,19.00,24.00,280.00,0.25
        """
        let pts = try ASOSSeries.parse(Data(csv.utf8))
        XCTAssertEqual(pts.count, 3)
        XCTAssertEqual(pts.first?.time, utc("2026-12-12T16:53:00Z"))
        XCTAssertNil(pts.first?.gustKnots)
        XCTAssertEqual(pts[1].visibilityMiles, 0.25)
        XCTAssertEqual(try XCTUnwrap(ASOSSeries.trend(pts, hours: 3) { $0.dewF }), -6)
        XCTAssertThrowsError(try ASOSSeries.parse(Data("Too many requests from your IP address, slow down.".utf8)))
        let url = ASOSSeries.url(station: "GFK", hours: 12, now: utc("2026-12-12T20:00:00Z")).absoluteString
        XCTAssertTrue(url.contains("station=GFK"))
        XCTAssertTrue(url.contains("hour1=8"))
    }
}

final class ProbSevereTests: XCTestCase {
    func testParse() throws {
        let snap = try ProbSevere.parse(try fixture("probsevere.json"))
        XCTAssertEqual(snap.valid, utc("2026-12-12T20:20:38Z"))
        XCTAssertEqual(snap.cells.count, 4)
        let c = snap.cells[0]
        XCTAssertEqual(c.id, "115191")
        XCTAssertEqual(c.probSevere, 13)
        XCTAssertEqual(c.probTor, 3)
        // The file says 29.72, -92 (cut to a whole degree); the outline is around -92.6.
        XCTAssertEqual(c.center.lat, 29.72, accuracy: 0.05)
        XCTAssertEqual(c.center.lon, -92.6, accuracy: 0.1)
        // MOTION_EAST 6.8, MOTION_SOUTH −1 → moving east, a little north.
        let heading = try XCTUnwrap(c.headingDegrees)
        XCTAssertEqual(heading, 82, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(c.speedMph), 15.4, accuracy: 0.5)
    }

    /// Five storms from a real file (May 17, 2026), nothing changed: two are bent so much that the middle of their area
    /// is outside them.
    func testMiddleIsOnTheStorm() throws {
        let data = try fixture("probsevere-middle.json"), snap = try ProbSevere.parse(data)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let props = try XCTUnwrap(root["features"] as? [[String: Any]]).compactMap { $0["properties"] as? [String: Any] }
        XCTAssertEqual(snap.cells.count, 5)
        var bent = 0
        for (c, p) in zip(snap.cells, props) {
            let shape = GeoShape(ring: c.outline), area = try XCTUnwrap(Geo.centroid(shape))
            XCTAssertLessThan(try XCTUnwrap(Geo.distance(from: c.center, to: shape)).miles, 0.05, c.id)
            XCTAssertLessThan(Geo.distanceMiles(c.center, area), 5, c.id)
            if !Geo.contains(shape, area) { bent += 1 }
            // The file's latitude is good, so the two agree on it.
            XCTAssertEqual(c.center.lat, try XCTUnwrap(Double(p["MLAT"] as? String ?? "")), accuracy: 0.12, c.id)
        }
        XCTAssertEqual(bent, 2)
        XCTAssertEqual(ProbSevere.middle(of: [GeoPoint(lat: 41, lon: -96), GeoPoint(lat: 41, lon: -96), GeoPoint(lat: 41, lon: -96)]), GeoPoint(lat: 41, lon: -96))
    }

    /// How far off the file's own middle is. Runs only where PROBSEVERE_FILES names a folder of real files, so not in CI.
    func testMeasureRealFiles() throws {
        guard let root = ProcessInfo.processInfo.environment["PROBSEVERE_FILES"] else { throw XCTSkip("no files here") }
        let files = try XCTUnwrap(FileManager.default.enumerator(atPath: root)).compactMap { $0 as? String }.filter { $0.hasSuffix(".json") }.sorted()
        var before: [Double] = [], outsideBefore = 0, outsideAfter = 0, bent = 0, moved: [Double] = [], wrongWay = 0
        for (i, f) in files.enumerated() where i % 12 == 0 {
            let data = try Data(contentsOf: URL(fileURLWithPath: root).appendingPathComponent(f))
            guard let snap = try? ProbSevere.parse(data), let r = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let features = r["features"] as? [[String: Any]], features.count == snap.cells.count else { continue }
            for (c, x) in zip(snap.cells, features) {
                let p = x["properties"] as? [String: Any]
                guard let la = Double(p?["MLAT"] as? String ?? ""), let lo = Double(p?["MLON"] as? String ?? "") else { continue }
                let old = GeoPoint(lat: la, lon: lo), shape = GeoShape(ring: c.outline)
                before.append(Geo.distanceMiles(old, c.center))
                if !Geo.contains(shape, old) { outsideBefore += 1 }
                if Geo.distance(from: c.center, to: shape)!.miles > 0.05 { outsideAfter += 1 }
                if let a = Geo.centroid(shape), !Geo.contains(shape, a) { bent += 1; moved.append(Geo.distanceMiles(a, c.center)) }
                // Somebody 20 miles south of the storm: is it said to be somewhere else by 45 degrees or more?
                let you = Geo.destination(from: c.center, bearingDegrees: 180, miles: 20)
                if abs(Geo.normalizeDegrees(Geo.bearing(from: you, to: old) + 180) - 180) >= 45 { wrongWay += 1 }
            }
        }
        before.sort(); moved.sort()
        print("MEASURE \(before.count) storms. Before: median \(before[before.count / 2]) mi off, most \(before.last!), outside their outline \(outsideBefore), direction 45+ degrees off from 20 mi south \(wrongWay). After: outside \(outsideAfter); bent \(bent), moved to the edge by at most \(moved.last ?? 0) mi")
    }

    func testListing() {
        let html = """
        <a href="MRMS_PROBSEVERE_20261212_201837.json">MRMS_PROBSEVERE_20261212_201837.json</a>
        <a href="MRMS_PROBSEVERE_20261212_202038.json">MRMS_PROBSEVERE_20261212_202038.json</a>
        <a href="MRMS_PROBSEVERE_20261211_235959.json">x</a>
        """
        XCTAssertEqual(ProbSevere.latestFile(inListing: Data(html.utf8))?.lastPathComponent, "MRMS_PROBSEVERE_20261212_202038.json")
        XCTAssertNil(ProbSevere.latestFile(inListing: Data("<html></html>".utf8)))
    }

    func testNearbyClosestApproach() {
        // A storm 30 mi west of you moving east at 30 kt: closest approach ~0 mi in about 52 min.
        let you = GeoPoint(lat: 41.0, lon: -96.0)
        let start = Geo.destination(from: you, bearingDegrees: 270, miles: 30)
        let cell = ProbSevereCell(id: "1", probSevere: 80, probTor: 40, probHail: 50, probWind: 30, mesh: 1.5, flashRate: 20,
                                  flashDensity: nil, mlCAPE: nil, srh01: nil, ebShear: nil,
                                  outline: [start, start, start], center: start, motion: WindVector(u: 30, v: 0))
        let far = ProbSevereCell(id: "2", probSevere: 90, probTor: 0, probHail: 0, probWind: 0, mesh: nil, flashRate: nil,
                                 flashDensity: nil, mlCAPE: nil, srh01: nil, ebShear: nil, outline: [],
                                 center: GeoPoint(lat: 45, lon: -96), motion: nil)
        let n = ProbSevere.nearby([cell, far], to: you, within: 150)
        XCTAssertEqual(n.count, 1)
        XCTAssertEqual(n[0].bearing, 270, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(n[0].closestMinutes), 30 / (30 * 1.150779) * 60, accuracy: 2)
        XCTAssertEqual(try XCTUnwrap(n[0].closestMiles), 0, accuracy: 1)
    }
}

final class OldStationTests: XCTestCase {
    private func ob(_ id: String, _ time: String, lat: Double, vis: Double = 10) -> SurfaceOb {
        SurfaceOb(station: id, name: id, network: "ND_ASOS", point: GeoPoint(lat: lat, lon: -97), time: utc(time), tempF: 10, dewF: 5,
                  windKnots: 20, gustKnots: nil, windDirection: 330, visibilityMiles: vis, pressureMb: nil, weather: nil)
    }

    func testADeadStationIsNotTheNearest() {
        let here = GeoPoint(lat: 47.9, lon: -97)
        let dead = ob("DEAD", "2026-12-22T19:00:00Z", lat: 47.9, vis: 0.25), live = ob("LIVE", "2026-12-23T00:53:00Z", lat: 48.3, vis: 0.5)
        XCTAssertEqual(SurfaceObs.nearest([dead, live], to: here).map(\.ob.station), ["LIVE", "DEAD"])
        XCTAssertEqual(SurfaceObs.lowVisibility([dead, live], near: here, within: 100).map(\.ob.station), ["LIVE"])
        // No signal for hours: everything is equally old, so distance decides and the age is shown.
        XCTAssertEqual(SurfaceObs.nearest([dead], to: here).first?.ob.station, "DEAD")
        let now = utc("2026-12-23T01:00:00Z")
        // One station with a fast clock doesn't push the working ones out.
        let fast = ob("FAST", "2026-12-23T04:00:00Z", lat: 48.5)
        XCTAssertEqual(SurfaceObs.lowVisibility([live, fast], near: here, within: 100, now: now).map(\.ob.station), ["LIVE"])
        XCTAssertEqual(SurfaceObs.nearest([live, fast], to: here, now: now).first?.ob.station, "LIVE")
        XCTAssertTrue(SurfaceObs.isOld(dead, now: now))
        XCTAssertFalse(SurfaceObs.isOld(live, now: now))
        let r = Glance.readouts(ob: dead, obMiles: 0, kinematics: nil, sbCAPE: nil, nearest: nil, sunset: nil, now: now)
        XCTAssertTrue(["temp", "wind", "vis"].allSatisfy { id in r.first { $0.id == id }?.detail?.hasSuffix("6 h old") == true }, "\(r)")
    }

    func testVisibilityAndCalm() {
        XCTAssertEqual(SurfaceObs.visibilityText(0.25), "0.25")
        XCTAssertEqual(SurfaceObs.visibilityText(1.5), "1.5")
        XCTAssertEqual(SurfaceObs.visibilityText(4), "4")
        var calm = ob("A", "2026-12-23T00:53:00Z", lat: 47)
        calm.windKnots = 0
        calm.windDirection = nil
        let r = Glance.readouts(ob: calm, obMiles: 1, kinematics: nil, sbCAPE: nil, nearest: nil, sunset: nil, now: utc("2026-12-23T01:00:00Z"))
        XCTAssertEqual(r.first { $0.id == "wind" }?.value, "Calm")
    }
}

final class MeteogramTests: XCTestCase {
    func testParse() throws {
        let json = """
        {"latitude":47.9,"longitude":-97.0,"elevation":255,"hourly_units":{"visibility":"ft"},
         "hourly":{"time":[1780000000,1780003600],"temperature_2m":[70.5,null],"dew_point_2m":[60,61],
         "wind_speed_10m":[12,14],"wind_gusts_10m":[20,25],"wind_direction_10m":[180,190],"cape":[1500,1800],
         "precipitation":[0,0.1],"snowfall":[0,0],"visibility":[52800,1000],"cloud_cover":[20,80]}}
        """
        let m = try MeteogramSource.parse(Data(json.utf8))
        XCTAssertEqual(m.hours.count, 1)   // the hour without a temperature is dropped
        XCTAssertEqual(m.hours[0].visibilityMiles ?? 0, 10, accuracy: 0.01)
        XCTAssertEqual(m.hours[0].cape, 1500)
        XCTAssertTrue(MeteogramSource.url(point: GeoPoint(lat: 47.9, lon: -97)).absoluteString.contains("temperature_unit=fahrenheit"))
    }
}

final class PanelTests: XCTestCase {
    func testMesoSectors() {
        XCTAssertEqual(PanelSources.mesoSector(for: GeoPoint(lat: 47.925, lon: -97.033)), "13")   // Grand Forks
        XCTAssertEqual(PanelSources.mesoSector(for: GeoPoint(lat: 41.257, lon: -95.934)), "14")   // Omaha
        XCTAssertEqual(PanelSources.mesoSector(for: GeoPoint(lat: 37.69, lon: -97.34)), "14")     // Wichita
        XCTAssertEqual(PanelSources.mesoSector(for: GeoPoint(lat: 44.08, lon: -103.23)), "13")    // Rapid City
        XCTAssertEqual(PanelSources.mesoanalysisLayers(sector: "13", param: "stpc").map(\.lastPathComponent),
                       ["topo.gif", "cnty.gif", "stpc.gif", "hiway.gif"])
    }

    func testLayoutsAndAutoMode() {
        XCTAssertEqual(PanelLayout.panels(for: .road).count, 4)
        XCTAssertTrue(PanelLayout.panels(for: .winter).contains(.wssi))
        XCTAssertFalse(PanelLayout.panels(for: .planning).contains(.und))
        XCTAssertTrue(PanelLayout.panels(for: .planning, nearGrandForks: true).contains(.und))
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: -10, month: 6, localHour: 22), .night)
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: 20, month: 1, localHour: 12), .winter)
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: 40, month: 6, localHour: 9), .planning)
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: 40, month: 6, localHour: 16), .road)
        XCTAssertEqual(PanelLayout.columns(for: .road, width: 1366), 2)
        XCTAssertEqual(PanelLayout.columns(for: .planning, width: 1366), 4)
        XCTAssertEqual(PanelLayout.columns(for: .planning, width: 390), 1)
    }

    func testAutoStaysWinterAtNight() {
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: -30, month: 12, localHour: 21), .winter)
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: -30, month: 3, localHour: 5), .winter)
        XCTAssertEqual(PanelLayout.autoMode(sunAltitude: -30, month: 4, localHour: 23), .night)
    }

    /// Live answer of December 23, 2026.
    func testWSSITimes() throws {
        let json = #"{"features":[{"attributes":{"issue_time":"00Z 2026/12/23","start_time":"00Z 2026/12/23","end_time":"00Z 2026/12/24","idp_filedate":1797987234000}}]}"#
        let t = try XCTUnwrap(try PanelSources.parseWSSITimes(Data(json.utf8)))
        XCTAssertEqual(t.issued, utc("2026-12-23T00:00:00Z"))
        XCTAssertEqual(t.end, utc("2026-12-24T00:00:00Z"))
        XCTAssertNil(try PanelSources.parseWSSITimes(Data(#"{"features":[]}"#.utf8)))
        XCTAssertThrowsError(try PanelSources.parseWSSITimes(Data(#"{"error":{"code":500}}"#.utf8)))
        XCTAssertTrue(PanelSources.wssiTimesURL(layer: 24).absoluteString.contains("MapServer/24/query?where=1"))
        XCTAssertTrue(PanelSources.wssiLayers.contains { $0.id == 26 })
    }

    func testUnreadableWSSITimesAreNotNoImpacts() {
        XCTAssertThrowsError(try PanelSources.parseWSSITimes(Data(#"{"features":[{"attributes":{"issue_time":"soon"}}]}"#.utf8)))
        XCTAssertThrowsError(try PanelSources.parseWSSITimes(Data(#"{"features":[{"attributes":{}}]}"#.utf8)))
    }

    /// Data Saver holds the picture while the times keep refreshing.
    func testAnOldPictureNeverGetsNewTimes() {
        let issued = utc("2026-12-23T00:00:00Z"), now = utc("2026-12-23T01:00:00Z")
        XCTAssertEqual(WSSITimes.match(pictureAt: utc("2026-12-22T14:00:00Z"), timesAt: now, issued: issued), .pictureOlder)
        XCTAssertEqual(WSSITimes.match(pictureAt: utc("2026-12-22T23:59:00Z"), timesAt: utc("2026-12-23T00:01:00Z"), issued: issued), .pictureOlder)
        XCTAssertEqual(WSSITimes.match(pictureAt: utc("2026-12-23T00:30:00Z"), timesAt: now, issued: issued), .pictureOlder)
        XCTAssertEqual(WSSITimes.match(pictureAt: utc("2026-12-22T14:00:00Z"), timesAt: now, issued: nil), .pictureOlder)
        XCTAssertEqual(WSSITimes.match(pictureAt: now.addingTimeInterval(-60), timesAt: now, issued: issued), .matches)
        XCTAssertEqual(WSSITimes.match(pictureAt: now, timesAt: utc("2026-12-22T14:00:00Z"), issued: utc("2026-12-22T12:00:00Z")), .timesOlder)
    }

    func testPicturesOfOneSquareShareACenter() {
        let a = GeoBox.gridCenter(GeoPoint(lat: 47.76, lon: -97.24)), b = GeoBox.gridCenter(GeoPoint(lat: 48.2, lon: -96.8))
        XCTAssertEqual(a, b)
        let f = GeoBox.around(a).fraction(of: GeoPoint(lat: 48.2, lon: -96.8))
        XCTAssertGreaterThan(f.x, 0.5)
        XCTAssertLessThan(f.y, 0.5)
    }

    func testBoxesAndURLs() {
        let box = GeoBox.around(GeoPoint(lat: 47.9, lon: -97), latSpan: 6, aspect: 4.0 / 3.0)
        XCTAssertEqual(box.north - box.south, 6, accuracy: 1e-9)
        XCTAssertEqual(box.east - box.west, 8 / cos(47.9 * .pi / 180), accuracy: 1e-6)
        let f = box.fraction(of: GeoPoint(lat: 47.9, lon: -97))
        XCTAssertEqual(f.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(f.y, 0.5, accuracy: 1e-9)
        let re = PanelSources.realEarthImage(products: ["A", "B"], box: box, width: 600, height: 450).absoluteString
        XCTAssertTrue(re.contains("products=A,B"))
        XCTAssertTrue(re.contains("bounds=44.90,"))
        XCTAssertTrue(re.contains("labels=google"))
        let w = PanelSources.wssiOverlay(layer: 24, box: box, width: 600, height: 450).absoluteString
        XCTAssertTrue(w.contains("layers=show:24"))
        XCTAssertTrue(w.contains("imageSR=4326"))
        XCTAssertEqual(PanelSources.satelliteProduct(.auto, daylight: false), "G19-ABI-CONUS-BAND13")
        XCTAssertEqual(PanelSources.parseRealEarthTimes(Data(#"{"X":["20261212.201117","20261212.200117"]}"#.utf8), product: "X"),
                       ["20261212.200117", "20261212.201117"])
        XCTAssertEqual(PanelSources.realEarthDate("20261212.200117"), utc("2026-12-12T20:01:17Z"))
        XCTAssertEqual(PanelSources.parseIRValue(Data(#"{"G19-ABI-CONUS-BAND13":["266.4 brightness temp. (K)"]}"#.utf8)), 266.4)
        XCTAssertTrue(PanelSources.nearGrandForks(GeoPoint(lat: 46.88, lon: -96.79)))   // Fargo
        XCTAssertFalse(PanelSources.nearGrandForks(GeoPoint(lat: 41.26, lon: -95.93)))
    }
}
