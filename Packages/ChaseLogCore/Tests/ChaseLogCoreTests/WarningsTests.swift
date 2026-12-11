import Foundation
import XCTest
import ChaseKit
import StormRadioCore
@testable import ChaseLogCore

final class WarningsTests: XCTestCase {
    func testTimeInsideOnePolygon() {
        // Drive east at 60 mph for 60 minutes from -97.0: a box covering -96.9…-96.7 is crossed in ~ 10 minutes.
        let track = drive(minutes: 60)
        let w = warning("m1", shape: GeoShape(ring: [GeoPoint(lat: 46.9, lon: -96.9), GeoPoint(lat: 46.9, lon: -96.7),
                                                      GeoPoint(lat: 47.1, lon: -96.7), GeoPoint(lat: 47.1, lon: -96.9)]),
                        sent: t0, expires: t0.addingTimeInterval(3600))
        var snaps: [WarningSnapshot] = []
        XCTAssertTrue(WarningArchive.record([("KFGF.TO.W.0001", w)], into: &snaps, now: t0))
        snaps[0].lastSeen = t0.addingTimeInterval(3600)
        let inside = WarningsInside.compute(track: track, snapshots: snaps)
        XCTAssertEqual(inside.count, 1)
        let mins = inside[0].seconds / 60
        // 0.2° of longitude at 47° N ≈ 9.4 miles ≈ 9.4 minutes at 60 mph.
        XCTAssertEqual(mins, 9.4, accuracy: 1.0)
        XCTAssertEqual(inside[0].event, "Tornado Warning")
        XCTAssertLessThan(inside[0].firstInside, inside[0].lastInside)
    }

    func testExpiredAndCancelledWarningsDontCount() {
        let track = drive(minutes: 60)
        let shape = box(lat: 47.0, lon: -96.6, half: 0.5) // covers the whole drive
        // Expires 10 minutes in.
        var snaps: [WarningSnapshot] = []
        WarningArchive.record([("K1", warning("a", shape: shape, sent: t0, expires: t0.addingTimeInterval(600)))], into: &snaps, now: t0)
        snaps[0].lastSeen = t0.addingTimeInterval(3600)
        XCTAssertEqual(WarningsInside.compute(track: track, snapshots: snaps)[0].seconds / 60, 10, accuracy: 0.6)
        // Last seen active at 20 minutes (cancelled early): counts until 20 min + grace.
        var snaps2: [WarningSnapshot] = []
        WarningArchive.record([("K2", warning("b", shape: shape, sent: t0, expires: t0.addingTimeInterval(3600)))], into: &snaps2, now: t0)
        snaps2[0].lastSeen = t0.addingTimeInterval(1200)
        let mins = WarningsInside.compute(track: track, snapshots: snaps2)[0].seconds / 60
        XCTAssertEqual(mins, 20 + WarningsInside.lastSeenGraceSeconds / 60, accuracy: 0.6)
    }

    func testNewVersionReplacesOldPolygon() {
        let track = drive(minutes: 60)
        let big = box(lat: 47.0, lon: -96.6, half: 0.5)
        let tiny = box(lat: 50.0, lon: -90.0, half: 0.1) // far away
        var snaps: [WarningSnapshot] = []
        WarningArchive.record([("K", warning("v1", shape: big, sent: t0, expires: t0.addingTimeInterval(3600)))], into: &snaps, now: t0)
        // At 15 minutes an update moves the polygon away.
        let t15 = t0.addingTimeInterval(900)
        WarningArchive.record([("K", warning("v2", shape: tiny, sent: t15, expires: t0.addingTimeInterval(3600)))], into: &snaps, now: t15)
        XCTAssertEqual(snaps.count, 2)
        for i in snaps.indices { snaps[i].lastSeen = t0.addingTimeInterval(3600) }
        let inside = WarningsInside.compute(track: track, snapshots: snaps)
        XCTAssertEqual(inside.count, 1)
        XCTAssertEqual(inside[0].seconds / 60, 15, accuracy: 0.6)
    }

    func testRecordUpdatesLastSeenAndSkipsNonWarnings() {
        var snaps: [WarningSnapshot] = []
        let shape = box(lat: 47, lon: -97, half: 0.2)
        let watch = warning("w", event: "Tornado Watch", shape: shape, sent: t0, expires: t0.addingTimeInterval(3600))
        XCTAssertFalse(WarningArchive.record([("W", watch)], into: &snaps, now: t0))
        let tor = warning("x", shape: shape, sent: t0, expires: t0.addingTimeInterval(3600))
        WarningArchive.record([("X", tor)], into: &snaps, now: t0)
        WarningArchive.record([("X", tor)], into: &snaps, now: t0.addingTimeInterval(30))
        XCTAssertEqual(snaps.count, 1)
        XCTAssertEqual(snaps[0].lastSeen, t0.addingTimeInterval(30))
    }

    func testTagsMergeAcrossVersions() {
        let track = drive(minutes: 30)
        let shape = box(lat: 47.0, lon: -96.8, half: 0.5)
        var a = warning("a", shape: shape, sent: t0, expires: t0.addingTimeInterval(3600))
        a.tornadoDetection = .radarIndicated
        var b = warning("b", shape: shape, sent: t0.addingTimeInterval(600), expires: t0.addingTimeInterval(3600))
        b.tornadoDetection = .observed
        b.tornadoDamage = .considerable
        var snaps: [WarningSnapshot] = []
        WarningArchive.record([("K", a)], into: &snaps, now: t0)
        WarningArchive.record([("K", b)], into: &snaps, now: t0.addingTimeInterval(600))
        for i in snaps.indices { snaps[i].lastSeen = t0.addingTimeInterval(3600) }
        let w = WarningsInside.compute(track: track, snapshots: snaps)[0]
        XCTAssertEqual(w.tornadoDetection, "OBSERVED")
        XCTAssertEqual(w.damageTag, "CONSIDERABLE")
        XCTAssertTrue(w.pds)
    }

    func testGapsInTrackDontCount() {
        var track = drive(minutes: 10)
        track += drive(from: t0.addingTimeInterval(3600), lon: -96.9, minutes: 10)
        let shape = box(lat: 47.0, lon: -96.8, half: 0.5)
        var snaps: [WarningSnapshot] = []
        WarningArchive.record([("K", warning("a", shape: shape, sent: t0, expires: t0.addingTimeInterval(7200)))], into: &snaps, now: t0)
        snaps[0].lastSeen = t0.addingTimeInterval(7200)
        XCTAssertEqual(WarningsInside.compute(track: track, snapshots: snaps)[0].seconds / 60, 20, accuracy: 0.6)
    }

    func testSimplifyCapsRing() {
        let ring = (0..<1000).map { i in GeoPoint(lat: 47 + sin(Double(i) / 1000 * 2 * .pi), lon: -97 + cos(Double(i) / 1000 * 2 * .pi)) }
        let s = WarningArchive.simplify(GeoShape(ring: ring))
        XCTAssertLessThanOrEqual(s.polygons[0].outer.count, 301)
        XCTAssertTrue(Geo.contains(s, GeoPoint(lat: 47, lon: -97)))
    }
}
