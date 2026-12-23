import StormRadioCore
import Foundation
@testable import MapToolsCore
@testable import CoreCheckCore

/// The calls under test, apart from the counting, so the same counts can be run on an older version.
extension RoadReplayTests {
    static func drive(_ you: GeoPoint, _ way: Double, _ c: CoreStorm, _ others: [CoreStorm], _ net: RoadNetwork, _ cond: RoadConditions, _ now: Date) throws -> CoreDrive {
        try CoreDrive.check(from: you, heading: way, storm: c, others: others, network: net, conditions: cond, now: now)
    }
    static func card(_ c: CoreStorm, _ now: Date) -> GeoPoint { c.moved(to: now).center }
    static func escape(_ you: GeoPoint, _ way: Double, _ c: CoreStorm, _ others: [CoreStorm], _ r: Router, _ now: Date) -> Route? {
        let o = OtherStorms(storms: others.map(\.tracked), warnings: now, radar: now)
        return EscapeCheck.run(from: you, heading: way, storm: c.tracked, others: o, router: r, now: now).options.first?.route
    }
    static func level(_ c: CoreStorm, _ h: CoreHistory, _ all: [CoreStorm], _ now: Date) -> CoreVerdict.Level {
        let near = all.filter { $0.id != c.id && abs($0.outline[0].lat - c.outline[0].lat) < 0.7 && abs($0.outline[0].lon - c.outline[0].lon) < 1 }
        let s = CoreSituation(storm: c, trend: h.trend(c), others: near, trends: Dictionary(uniqueKeysWithValues: near.compactMap { o in h.trend(o).map { (o.id, $0) } }), now: now,
                              warnings: [], warningsAsOf: now, reports: [], reportsAsOf: now, drive: ReplayTests.easyRoad)
        return CoreVerdict(reasons: CoreVerdict.check(s).reasons.filter { !$0.id.hasPrefix("night") || $0.level == .stayOut }).level
    }
}
