import XCTest
import ChaseKit
import StormRadioCore
@testable import MapCore

/// Spec 20 item 4: every NWS alert type on the map.
final class NWSAlertsLayerTests: XCTestCase {
    func testCategories() {
        XCTAssertEqual(NWSAlertCategory.of(event: "Tornado Warning"), .warning)
        XCTAssertEqual(NWSAlertCategory.of(event: "Blizzard Warning"), .warning)
        XCTAssertEqual(NWSAlertCategory.of(event: "Civil Emergency Message"), .warning)
        XCTAssertEqual(NWSAlertCategory.of(event: "Winter Storm Watch"), .watch)
        XCTAssertEqual(NWSAlertCategory.of(event: "Wind Advisory"), .advisory)
        XCTAssertEqual(NWSAlertCategory.of(event: "Air Quality Alert"), .advisory)
        XCTAssertEqual(NWSAlertCategory.of(event: "Special Weather Statement"), .statement)
        XCTAssertEqual(NWSAlertCategory.of(event: "Hazardous Weather Outlook"), .statement)
        XCTAssertEqual(NWSAlertCategory.warning.layerID, MapEngineInfo.warnings)
        for c in NWSAlertCategory.allCases {
            XCTAssertTrue(c.layerID.hasPrefix("map."))
            XCTAssertTrue(MapEngineInfo.layer(c.layerID).defaultVisible, "\(c) starts on")
            XCTAssertFalse(NWSHazardColors.legend(c).isEmpty)
        }
    }

    func testHazardMapColors() {
        XCTAssertEqual(NWSHazardColors.color("Tornado Warning"), "#FF0000")
        XCTAssertEqual(NWSHazardColors.color("Severe Thunderstorm Warning"), "#FFA500")
        XCTAssertEqual(NWSHazardColors.color("Blizzard Warning"), "#FF4500")
        XCTAssertEqual(NWSHazardColors.color("Winter Weather Advisory"), "#7B68EE")
        XCTAssertEqual(NWSHazardColors.color("Tornado Watch"), "#FFFF00")
        // Something new still gets a color for its kind.
        XCTAssertEqual(NWSHazardColors.color("Brand New Warning"), "#FF6347")
    }

    func testBundledOutlines() throws {
        let outlines = NWSOutlines.shared
        XCTAssertGreaterThan(outlines.count, 6000)
        // A Grand Forks forecast zone and Grand Forks County.
        for ugc in ["NDZ027", "NDC035"] {
            let shape = try XCTUnwrap(outlines.shape(ugc: ugc), ugc)
            let pts = shape.polygons.flatMap(\.outer)
            XCTAssertGreaterThan(pts.count, 4)
            for p in pts {
                XCTAssertTrue((47...48.5).contains(p.lat) && (-98.5 ... -96.5).contains(p.lon), "\(ugc) \(p)")
            }
        }
        XCTAssertNil(outlines.shape(ugc: "XXZ999"))
        // Delta decoding.
        let small = NWSOutlines(data: Data(#"{"scale":1000,"outlines":{"AAZ001":[[-97000,47000,1000,0,0,1000,-1000,0]]}}"#.utf8))
        let ring = try XCTUnwrap(small.shape(ugc: "AAZ001")).polygons[0].outer
        XCTAssertEqual(ring.map(\.lon), [-97, -96, -96, -97])
        XCTAssertEqual(ring.map(\.lat), [47, 47, 48, 48])
    }

    func testZoneAlertsDrawFromOutlines() throws {
        var winter = WeatherAlert(id: "w1", event: "Winter Storm Warning")
        winter.ugc = ["NDZ027", "NDZ030"]
        var svr = WeatherAlert(id: "s1", event: "Severe Thunderstorm Warning")
        svr.geometry = GeoShape(ring: [GeoPoint(lat: 47, lon: -97), GeoPoint(lat: 47, lon: -96.8), GeoPoint(lat: 47.2, lon: -96.8)])
        var unknown = WeatherAlert(id: "u1", event: "Blizzard Warning")
        unknown.ugc = ["XXZ001"]
        let watch = WeatherAlert(id: "x", event: "Tornado Watch")
        let json = NWSAlertsLayer.geoJSON([winter, svr, unknown, watch], category: .warning, radioInRange: ["s1"]).value.compactJSON
        XCTAssertTrue(json.contains("\"w1\""))
        XCTAssertTrue(json.contains("\"s1\""))
        XCTAssertFalse(json.contains("\"u1\""), "no shape, nothing to draw")
        XCTAssertFalse(json.contains("Tornado Watch"), "watches go on their own layer")
        XCTAssertTrue(json.contains("#FF69B4"))
    }

    func testCoverage() {
        let base = MapAlertCoverage.states(box: nil, wholeUS: false, extraArea: true)!
        for s in ["ND", "SD", "NE", "MN", "IA", "KS", "MT", "WY", "CO", "MO", "WI", "OK"] { XCTAssertTrue(base.contains(s), s) }
        XCTAssertFalse(base.contains("TX"))
        // Looking at Texas adds it; Data Saver on cellular leaves it out.
        let texas = (south: 31.0, west: -100.0, north: 33.0, east: -97.0)
        XCTAssertTrue(MapAlertCoverage.states(box: texas, wholeUS: false, extraArea: true)!.contains("TX"))
        XCTAssertFalse(MapAlertCoverage.states(box: texas, wholeUS: false, extraArea: false)!.contains("TX"))
        // Whole U.S., or looking at most of it: everything.
        XCTAssertNil(MapAlertCoverage.states(box: nil, wholeUS: true, extraArea: true))
        XCTAssertNil(MapAlertCoverage.states(box: (south: 25, west: -125, north: 49, east: -67), wholeUS: false, extraArea: true))
        // Whole U.S. while saving data keeps to the chase region.
        XCTAssertNotNil(MapAlertCoverage.states(box: nil, wholeUS: true, extraArea: false))
    }

    func testEveryWinterTypeHasItsOwnColorAndLayer() {
        let warnings = ["Blizzard Warning", "Winter Storm Warning", "Ice Storm Warning", "Snow Squall Warning", "Extreme Cold Warning",
                        "Wind Chill Warning", "High Wind Warning", "Lake Effect Snow Warning", "Dust Storm Warning"]
        let advisories = ["Winter Weather Advisory", "Cold Weather Advisory", "Wind Chill Advisory", "Wind Advisory", "Freezing Fog Advisory",
                          "Freezing Rain Advisory", "Lake Effect Snow Advisory"]
        for e in warnings { XCTAssertEqual(NWSAlertCategory.of(event: e), .warning, e) }
        for e in advisories { XCTAssertEqual(NWSAlertCategory.of(event: e), .advisory, e) }
        for e in warnings + advisories + ["Winter Storm Watch", "Extreme Cold Watch", "Wind Chill Watch", "Special Weather Statement"] {
            XCTAssertNotNil(NWSHazardColors.table[e], e)
        }
        XCTAssertGreaterThan(NWSAlertsLayer.priority("Blizzard Warning"), NWSAlertsLayer.priority("Winter Storm Warning"))
    }

    func testTodayIsJudgedInTheSameTimeZoneAsTheTimes() {
        var a = WeatherAlert(id: "t", event: "Blizzard Warning")
        a.ends = ISO8601DateFormatter().date(from: "2026-12-24T12:00:00Z")   // 6 AM CST Thursday
        let central = TimeZone(identifier: "America/Chicago")!
        // 7 PM CST Wednesday is already Thursday in UTC.
        let now = ISO8601DateFormatter().date(from: "2026-12-24T01:00:00Z")!
        XCTAssertEqual(NWSAlertTimes.text(a, now: now, timeZone: central), "Until 6:00 AM Thu")
    }

    func testTimes() {
        var a = WeatherAlert(id: "t", event: "Blizzard Warning")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        a.onset = now.addingTimeInterval(-600)
        a.ends = now.addingTimeInterval(3600)
        XCTAssertTrue(NWSAlertTimes.text(a, now: now, timeZone: TimeZone(identifier: "UTC")!).hasPrefix("Until "))
        a.onset = now.addingTimeInterval(7200)
        XCTAssertTrue(NWSAlertTimes.text(a, now: now, timeZone: TimeZone(identifier: "UTC")!).hasPrefix("From "))
    }
}
