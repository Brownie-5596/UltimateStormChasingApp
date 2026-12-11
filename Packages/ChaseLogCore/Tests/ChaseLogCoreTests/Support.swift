import Foundation
import XCTest
import ChaseKit
import StormRadioCore
@testable import ChaseLogCore

let t0 = Date(timeIntervalSince1970: 1_778_000_000) // a fixed afternoon in May 2026

func fixture(_ name: String) throws -> Data {
    let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

/// The repo's docs/guides folder (for tests that read the real guides).
var guidesRoot: URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/guides")
}

/// A straight drive east along `lat` starting at `lon`, one point every `every` seconds at `mph`.
func drive(from start: Date = t0, lat: Double = 47.0, lon: Double = -97.0, minutes: Double, mph: Double = 60, every: Double = 30) -> [TrackPoint] {
    var out: [TrackPoint] = []
    let milesPerDegLon = 69.172 * cos(lat * .pi / 180)
    var t = 0.0
    while t <= minutes * 60 {
        let miles = mph * t / 3600
        out.append(TrackPoint(time: start.addingTimeInterval(t), lat: lat, lon: lon + miles / milesPerDegLon, speed: mph / 2.236936, course: 90, accuracy: 10))
        t += every
    }
    return out
}

func box(lat: Double, lon: Double, half: Double) -> GeoShape {
    GeoShape(ring: [GeoPoint(lat: lat - half, lon: lon - half), GeoPoint(lat: lat - half, lon: lon + half),
                    GeoPoint(lat: lat + half, lon: lon + half), GeoPoint(lat: lat + half, lon: lon - half)])
}

func warning(_ id: String, event: String = "Tornado Warning", shape: GeoShape, sent: Date, expires: Date) -> WeatherAlert {
    var a = WeatherAlert(id: id, event: event)
    a.geometry = shape
    a.sent = sent
    a.expires = expires
    return a
}
