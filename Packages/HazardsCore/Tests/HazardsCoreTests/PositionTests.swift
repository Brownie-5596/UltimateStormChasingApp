import XCTest
import ChaseKit
import StormRadioCore
import MapCore
@testable import HazardsCore

final class PositionTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_060_200) // December 23, 2026, 3:10 PM in Chicago
    let zone = TimeZone(identifier: "America/Chicago")!
    let grandForks = GeoPoint(lat: 47.92, lon: -97.03)

    func at(_ minutes: Double, accuracy: Double = 0) -> HazardPosition { HazardPosition(point: grandForks, measured: now.addingTimeInterval(-minutes * 60), accuracyMiles: accuracy) }
    var listening: HazardPosition { HazardPosition(point: grandForks, measured: nil) }

    func testListSaysWhereAndHowOld() {
        XCTAssertEqual(at(2).listText(now: now, zone: zone), "From your position 2 min ago")
        XCTAssertTrue(at(4.9).isCurrent(now))
        XCTAssertFalse(at(5.1).isCurrent(now))
        XCTAssertEqual(at(60).listText(now: now, zone: zone), "This list is for where you were at 2:10 PM (1 hr ago), not where you are now.")
        XCTAssertTrue(at(24 * 60).listText(now: now, zone: zone).contains("3:10 PM on Dec 22"))
        XCTAssertTrue(listening.listText(now: now, zone: zone).contains("radio's listening point, not your GPS"))
        XCTAssertFalse(listening.isCurrent(now))
        XCTAssertFalse(at(1, accuracy: 4).isCurrent(now))
        XCTAssertTrue(at(1, accuracy: 4).listText(now: now, zone: zone).contains("about 4 miles"))
    }

    func testPageAndBanner() {
        XCTAssertNil(HazardPosition.problemText(at(2), now: now, zone: zone))
        XCTAssertTrue(HazardPosition.problemText(at(60), now: now, zone: zone)!.contains("from 2:10 PM (1 hr ago)"))
        XCTAssertTrue(HazardPosition.problemText(listening, now: now, zone: zone)!.contains("listening point"))
        XCTAssertNotNil(HazardPosition.problemText(nil, now: now, zone: zone))
        XCTAssertNotNil(HazardPosition.problemText(at(1, accuracy: 4), now: now, zone: zone))
    }

    func testGroundText() {
        XCTAssertNil(at(2).groundText(now: now, zone: zone))
        XCTAssertTrue(at(60).groundText(now: now, zone: zone)!.contains("2:10 PM"))
        XCTAssertTrue(listening.groundText(now: now, zone: zone)!.contains("listening point"))
    }

    func testAnOldPositionChecksMoreStates() {
        let near = HazardPosition.states(at(1), now: now)
        XCTAssertEqual(near, HazardState.near(grandForks, miles: 120))
        XCTAssertFalse(near.contains(.ne))
        let later = HazardPosition.states(at(120), now: now)
        XCTAssertTrue(Set(near).isSubset(of: later))
        XCTAssertTrue(later.contains(.sd), "160 miles down the road by now")
        XCTAssertEqual(HazardPosition.states(at(200), now: now), HazardState.allCases)
        XCTAssertEqual(HazardPosition.states(listening, now: now), HazardState.allCases, "the listening point says nothing about where you are")
        XCTAssertEqual(HazardPosition.states(nil, now: now), HazardState.allCases)
        XCTAssertEqual(at(1).bridgeMiles(now), 25)
        XCTAssertEqual(at(15).bridgeMiles(now), 45, accuracy: 0.1)
        XCTAssertEqual(listening.bridgeMiles(now), 60)
    }

    func testCardDistancesSayFromWhere() {
        let p = Geo.destination(from: grandForks, bearingDegrees: 180, miles: 12)
        XCTAssertEqual(at(1).distanceRow(to: p, now: now, zone: zone).label, "From you")
        XCTAssertEqual(at(1).distanceRow(to: p, now: now, zone: zone).value, "12 mi S")
        XCTAssertEqual(at(60).distanceRow(to: p, now: now, zone: zone).label, "From where you were at 2:10 PM")
        XCTAssertEqual(listening.distanceRow(to: p, now: now, zone: zone).label, "From the radio's listening point")
    }

    func testBannerOnlyMattersWithIceOrWhiteout() {
        let w = WinterStore(roads: HazardStore(), bridges: { BridgeList(data: Data()) }, towns: { [] })
        XCTAssertFalse(w.anyIceOrWhiteout(now: now))
        w.setObs([RoadOb(id: "x", name: "X", point: grandForks, time: now, visibilityMiles: 0.1)], from: StationFeeds.minnesotaURL)
        XCTAssertTrue(w.anyIceOrWhiteout(now: now))
        XCTAssertFalse(w.anyIceOrWhiteout(now: now.addingTimeInterval(6 * 3600)))
    }

    /// iOS often answers with a saved position first. With a speed in it, that used to count as driving there now.
    func testNoDrivingAlertsFromAnOldFix() {
        let fix = TrackPoint(time: now.addingTimeInterval(-3600), lat: 47.92, lon: -97.03, speed: 30, course: 180, accuracy: 10)
        XCTAssertNil(AheadOfMe.context(from: [fix], now: now))
        XCTAssertNotNil(AheadOfMe.context(from: [fix], now: fix.time.addingTimeInterval(5)))
        XCTAssertNotNil(AheadOfMe.context(from: [fix]))
    }
}
