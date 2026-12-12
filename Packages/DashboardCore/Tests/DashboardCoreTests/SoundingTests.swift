import XCTest
@testable import DashboardCore
import StormRadioCore

final class ThermoTests: XCTestCase {
    func testLCLAndThetaE() {
        // MetPy 1.7.1: LCL 864.2 hPa / 17.66 °C; θe 347.5 K.
        let l = Thermo.lcl(temperature: 30, dewpoint: 20, pressure: 1000)
        XCTAssertEqual(l.pressure, 864.2, accuracy: 2)
        XCTAssertEqual(l.temperature, 17.66, accuracy: 0.3)
        XCTAssertEqual(Thermo.thetaE(temperature: 30, dewpoint: 20, pressure: 1000), 347.5, accuracy: 1.5)
    }

    func testMoistLapse() {
        // MetPy: −8.48 °C at 500 hPa from 20 °C at 1000 hPa.
        XCTAssertEqual(Thermo.moistLapse(temperature: 20, from: 1000, to: 500), -8.48, accuracy: 0.6)
    }

    func testDewpointRoundTrip() {
        let w = Thermo.saturationMixingRatio(12, pressure: 900)
        XCTAssertEqual(Thermo.dewpoint(mixingRatio: w, pressure: 900), 12, accuracy: 0.01)
    }
}

final class SoundingTests: XCTestCase {
    func syntheticSounding() throws -> Sounding {
        try RAOBParser.parse(try fixture("raob-synthetic.json"), stationName: "Test")
    }

    func testSyntheticParcelsMatchMetPy() throws {
        let s = try syntheticSounding()
        XCTAssertEqual(s.levels.count, 20)
        let ix = ParcelMath.indices(s)
        // MetPy (no virtual temperature correction): SB 4357, ML 3447 J/kg; LCL 850.6 hPa.
        let sb = try XCTUnwrap(ix.parcel(.surface))
        XCTAssertEqual(sb.cape, 4357, accuracy: 4357 * 0.15)
        XCTAssertEqual(sb.lclPressure, 850.6, accuracy: 3)
        XCTAssertEqual(sb.lclHeight, 1530 - 400, accuracy: 120)
        XCTAssertNotNil(sb.lfcPressure)
        XCTAssertNotNil(sb.elPressure)
        XCTAssertLessThanOrEqual(sb.cin, 0)
        let ml = try XCTUnwrap(ix.parcel(.mixedLayer))
        XCTAssertEqual(ml.cape, 3447, accuracy: 3447 * 0.2)
        XCTAssertLessThan(ml.cape, sb.cape)
        let mu = try XCTUnwrap(ix.parcel(.mostUnstable))
        XCTAssertGreaterThanOrEqual(mu.cape, sb.cape - 1)
        // MetPy PW 1.37 in.
        XCTAssertEqual(try XCTUnwrap(ix.precipitableWater), 1.37, accuracy: 0.12)
        XCTAssertNotNil(ix.lapseRate700500)
        XCTAssertGreaterThan(try XCTUnwrap(ix.freezingLevel), 3000)
    }

    func testSyntheticKinematicsMatchMetPy() throws {
        let k = try syntheticSounding().windProfile.summary
        // MetPy: shear 0–6 km 66.6 kt; RM (31.3, 9.7) kt; SRH 0–1 332, 0–3 443 m²/s² (pressure-weighted mean wind there).
        XCTAssertEqual(try XCTUnwrap(k.shear06), 66.6, accuracy: 4)
        let rm = try XCTUnwrap(k.motion?.rightMover)
        XCTAssertEqual(rm.u, 31.3, accuracy: 4)
        XCTAssertEqual(rm.v, 9.7, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(k.srh01), 332, accuracy: 50)
        XCTAssertEqual(try XCTUnwrap(k.srh03), 443, accuracy: 60)
        let stp = Composites.stp(sbCAPE: 4357, lclHeight: 1130, srh01: 332, shear06Knots: 66.6)
        XCTAssertGreaterThan(stp, 4)
    }

    func testObservedKOAXWinterSounding() throws {
        let s = try RAOBParser.parse(try fixture("raob-koax.json"), stationName: "Omaha")
        XCTAssertEqual(s.title, "Omaha 12Z")
        XCTAssertEqual(s.station, "KOAX")
        XCTAssertEqual(s.levels.first?.pressure, 968)     // the 1000 hPa level below ground is dropped
        XCTAssertGreaterThan(s.levels.count, 50)
        let ix = ParcelMath.indices(s)
        XCTAssertEqual(ix.parcel(.surface)?.cape ?? 0, 0, accuracy: 25)   // MetPy: 0
        XCTAssertFalse(s.windProfile.isEmpty)
    }

    func testLatestSynopticTime() {
        XCTAssertEqual(RAOBStation.latestSynopticTime(now: utc("2026-06-01T13:00:00Z")), utc("2026-06-01T00:00:00Z"))
        XCTAssertEqual(RAOBStation.latestSynopticTime(now: utc("2026-06-01T14:00:00Z")), utc("2026-06-01T12:00:00Z"))
        XCTAssertEqual(RAOBStation.latestSynopticTime(now: utc("2026-06-01T01:00:00Z")), utc("2026-05-31T12:00:00Z"))
        XCTAssertEqual(RAOBStation.nearest(to: GeoPoint(lat: 47.9, lon: -97.0), count: 1).first?.station.id, "KINL")   // International Falls is nearer than Bismarck
        XCTAssertEqual(RAOBStation.nearest(to: GeoPoint(lat: 41.26, lon: -95.93), count: 1).first?.station.id, "KOAX")
    }

    func testOpenMeteoSounding() throws {
        // Two hours, surface at 980 hPa so the 1000 hPa level is underground.
        var hourly: [String: Any] = ["time": [1_780_000_000, 1_780_003_600]]
        hourly["surface_pressure"] = [980.0, 979.0]
        hourly["temperature_2m"] = [28.0, 29.0]
        hourly["dew_point_2m"] = [20.0, 20.0]
        hourly["wind_speed_10m"] = [12.0, 14.0]
        hourly["wind_direction_10m"] = [160.0, 165.0]
        let std: [Int: (Double, Double, Double)] = [1000: (120, 30, 21), 975: (330, 27, 19), 950: (560, 25, 18), 925: (790, 23, 17),
            900: (1020, 21, 15), 875: (1260, 19.5, 13), 850: (1500, 18, 11), 825: (1750, 16, 9), 800: (2010, 14, 6),
            775: (2270, 12, 3), 750: (2540, 10, 0), 700: (3100, 6, -5), 650: (3700, 1.5, -12), 600: (4330, -3, -18),
            550: (5000, -8, -25), 500: (5730, -13, -32), 450: (6520, -19, -38), 400: (7380, -26, -44), 350: (8320, -34, -50),
            300: (9380, -43, -56), 275: (9970, -48, -60), 250: (10600, -52, -64), 225: (11280, -55, -68), 200: (12000, -57, -70),
            175: (12800, -58, -74), 150: (13700, -60, -76), 125: (14800, -61, -78), 100: (16200, -63, -80)]
        for (p, v) in std {
            hourly["geopotential_height_\(p)hPa"] = [v.0, v.0]
            hourly["temperature_\(p)hPa"] = [v.1, v.1]
            hourly["dew_point_\(p)hPa"] = [v.2, NSNull()]
            hourly["wind_speed_\(p)hPa"] = [Double(20 + (1000 - p) / 20), Double(20 + (1000 - p) / 20)]
            hourly["wind_direction_\(p)hPa"] = [Double(180 + (1000 - p) / 10), Double(180 + (1000 - p) / 10)]
        }
        let root: [String: Any] = ["latitude": 41.26, "longitude": -95.93, "elevation": 300.0, "hourly": hourly]
        let data = try JSONSerialization.data(withJSONObject: root)
        let soundings = try OpenMeteoSounding.parse(data)
        XCTAssertEqual(soundings.count, 2)
        let s = soundings[0]
        XCTAssertEqual(s.levels.first?.pressure, 980)
        XCTAssertFalse(s.levels.contains { $0.pressure == 1000 })
        XCTAssertEqual(s.kind, .model)
        XCTAssertGreaterThan(ParcelMath.indices(s).parcel(.surface)?.cape ?? 0, 500)
        XCTAssertEqual(soundings[1].thermoLevels.count, 1)   // dewpoints missing aloft in hour 2
        let url = OpenMeteoSounding.url(point: GeoPoint(lat: 41.26, lon: -95.93)).absoluteString
        XCTAssertTrue(url.contains("models=gfs_hrrr"))
        XCTAssertTrue(url.contains("geopotential_height_500hPa"))
    }

    func testOpenMeteoErrorIsReadable() {
        let data = Data(#"{"error":true,"reason":"Daily API request limit exceeded. Please try again tomorrow."}"#.utf8)
        XCTAssertThrowsError(try OpenMeteoSounding.parse(data)) { e in
            XCTAssertEqual(e as? DashboardParseError, .server("Daily API request limit exceeded. Please try again tomorrow."))
        }
    }
}

final class KinematicsTests: XCTestCase {
    func testWindVector() {
        let w = WindVector(fromDirection: 270, speed: 10)
        XCTAssertEqual(w.u, 10, accuracy: 1e-9)
        XCTAssertEqual(w.v, 0, accuracy: 1e-9)
        XCTAssertEqual(w.fromDirection, 270, accuracy: 1e-6)
        XCTAssertEqual(w.towardDirection, 90, accuracy: 1e-6)
    }

    func testStraightHodograph() throws {
        // Westerly wind increasing 0 → 40 kt over 6 km.
        let levels = stride(from: 0.0, through: 8000, by: 500).map { z in
            WindLevel(heightAGL: z, wind: WindVector(u: min(z, 6000) / 6000 * 40, v: 0))
        }
        let p = WindProfile(levels)
        XCTAssertEqual(try XCTUnwrap(p.bulkShear(to: 6000)), 40, accuracy: 0.01)
        let b = try XCTUnwrap(p.bunkers)
        XCTAssertEqual(b.meanWind.u, 20, accuracy: 0.5)
        XCTAssertLessThan(b.rightMover.v, -14)          // right of eastward shear = south
        XCTAssertGreaterThan(b.leftMover.v, 14)
        // SRH = −cy·Δu for a straight hodograph.
        let expected = -(b.rightMover.v / 1.943844) * (40.0 / 6 / 1.943844)
        XCTAssertEqual(try XCTUnwrap(p.srh(to: 1000, storm: b.rightMover)), expected, accuracy: 0.5)
        XCTAssertNil(WindProfile(Array(levels.prefix(5))).bunkers)   // only to 2 km
    }
}

final class VWPTests: XCTestCase {
    func testParsesKOAXProduct() throws {
        let v = try VWPParser.parse(try fixture("vwp-koax.bin"), radar: "KOAX")
        XCTAssertEqual(v.radar, "KOAX")
        XCTAssertEqual(v.radarFeetMSL, 1262)
        XCTAssertEqual(v.time, utc("2026-12-12T20:10:00Z"))
        XCTAssertEqual(v.rows.first?.altitudeFeetMSL, 1800)
        XCTAssertEqual(v.rows.first?.u ?? 0, 11.8, accuracy: 0.01)
        XCTAssertEqual(v.rows.first?.v ?? 0, -11.1, accuracy: 0.01)
        XCTAssertGreaterThan(v.rows.count, 20)
        XCTAssertEqual(v.rows.last?.altitudeFeetMSL, 15000)
        // Rows are in order and unique.
        XCTAssertEqual(v.rows.map(\.altitudeFeetMSL), v.rows.map(\.altitudeFeetMSL).sorted())
        let prof = v.profile()
        XCTAssertEqual(prof.bottom, (1800 - 1262) * 0.3048, accuracy: 0.5)
        // Wind from 313° at 32 kt in the table.
        XCTAssertEqual(prof.levels.first?.wind.fromDirection ?? 0, 313, accuracy: 1.5)
        XCTAssertEqual(prof.levels.first?.wind.speed ?? 0, 31.5, accuracy: 1)
        let withSurface = v.profile(surfaceWind: WindVector(fromDirection: 290, speed: 15))
        XCTAssertEqual(withSurface.bottom, 0)
        XCTAssertNotNil(withSurface.bulkShear(to: 3000))
    }

    func testURL() {
        XCTAssertEqual(VWPParser.url(radar: "KMVX")?.absoluteString,
                       "https://tgftp.nws.noaa.gov/SL.us008001/DF.of/DC.radar/DS.48vwp/SI.kmvx/sn.last")
        XCTAssertNil(VWPParser.url(radar: "K1"))
    }

    func testGarbageThrows() {
        XCTAssertThrowsError(try VWPParser.parse(Data("hello".utf8), radar: "KOAX"))
    }
}
