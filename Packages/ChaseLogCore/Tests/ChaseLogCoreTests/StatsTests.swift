import Foundation
import XCTest
import ChaseKit
import StormRadioCore
@testable import ChaseLogCore

final class StatsTests: XCTestCase {
    func testSummary() {
        let homes = [HomePlace(name: "Base", lat: 47.0, lon: -97.1)]
        var track = drive(minutes: 60)                                     // 60 miles east
        let parkedStart = track.last!.time
        for i in 1...20 {                                                  // parked 20 minutes
            track.append(TrackPoint(time: parkedStart.addingTimeInterval(Double(i) * 60), lat: track.last!.lat, lon: track.last!.lon, speed: 0, accuracy: 10))
        }
        let chase = ChaseRecord(title: "Test", start: t0, end: t0.addingTimeInterval(90 * 60), timeZoneID: "America/Chicago")
        let s = ChaseStats.summarize(chase: chase, points: track, homes: homes)
        XCTAssertEqual(s.miles, 60, accuracy: 0.5)
        XCTAssertEqual(s.hours, 1.5, accuracy: 0.01)
        XCTAssertEqual(s.drivingHours, 1.0, accuracy: 0.02)
        XCTAssertEqual(s.stops, 1)
        XCTAssertEqual(s.homeName, "Base")
        XCTAssertEqual(s.maxMilesFromHome ?? 0, 64.7, accuracy: 1)
        XCTAssertEqual(s.states, ["ND", "MN"]) // crosses the Red River
        XCTAssertFalse(s.counties.isEmpty)
        XCTAssertNotNil(s.sunset)
        XCTAssertEqual(s.maxMph ?? 0, 60, accuracy: 0.5)
    }

    func testReportsNearRoute() {
        let track = drive(minutes: 60)
        let near = StormReport(id: "r1", source: .nwsLSR, category: .hail, typeText: "hail", magnitude: 1.75, unit: "in",
                               place: "3 N Somewhere", point: GeoPoint(lat: 47.05, lon: -96.5), eventTime: t0.addingTimeInterval(1200))
        let far = StormReport(id: "r2", source: .nwsLSR, category: .tornado, typeText: "tornado",
                              point: GeoPoint(lat: 45.0, lon: -96.5), eventTime: t0.addingTimeInterval(1200))
        let old = StormReport(id: "r3", source: .nwsLSR, category: .hail, typeText: "hail",
                              point: GeoPoint(lat: 47.0, lon: -96.5), eventTime: t0.addingTimeInterval(-5 * 3600))
        let found = ReportMatcher.near([near, far, old], track: track, start: t0, end: t0.addingTimeInterval(3600), radiusMiles: 10)
        XCTAssertEqual(found.map(\.id), ["r1"])
        XCTAssertLessThan(found[0].closestMiles, 5)
        XCTAssertEqual(found[0].title, "Hail 1.75 in · 3 N Somewhere")
        var list: [NearbyReport] = []
        XCTAssertTrue(ReportMatcher.merge(found, into: &list))
        XCTAssertFalse(ReportMatcher.merge(found, into: &list))
    }

    func testDurationText() {
        XCTAssertEqual(ChaseStats.durationText(seconds: 300), "5 min")
        XCTAssertEqual(ChaseStats.durationText(seconds: 3600 * 4 + 25 * 60), "4 h 25 min")
        XCTAssertEqual(ChaseStats.durationText(seconds: 7200), "2 h")
    }
}
