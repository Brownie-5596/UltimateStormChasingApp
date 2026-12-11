import Foundation
import ChaseKit
import StormRadioCore

/// Totals for a year of chasing.
public struct SeasonTotals: Codable, Hashable, Sendable {
    public var year: Int
    public var chases: Int
    public var miles: Double
    public var hours: Double
    public var drivingHours: Double
    public var tornadoes: Int
    public var largestHailInches: Double?
    public var warningsInside: Int
    public var tornadoWarningsInside: Int
    public var warningMinutes: Int
    public var states: [String]
    public var counties: Int
    public var fuelCost: Double
    public var totalCost: Double
    public var gallons: Double
    public var marks: Int
    public var recoveries: Int
    public var kestrelReadings: Int

    public var costPerMile: Double? { miles > 0 && totalCost > 0 ? totalCost / miles : nil }
    public var fuelPerMile: Double? { miles > 0 && fuelCost > 0 ? fuelCost / miles : nil }
}

/// One square of the season heat map.
public struct HeatCell: Hashable, Sendable {
    /// Center of the square.
    public var lat: Double
    public var lon: Double
    /// Size of the square, degrees.
    public var size: Double
    /// Miles driven in it (from points sampled every mile).
    public var count: Int
}

public enum Season {
    public static func years(_ chases: [ChaseRecord], timeZone: TimeZone = .current) -> [Int] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return Array(Set(chases.map { cal.component(.year, from: $0.start) })).sorted(by: >)
    }

    public static func chases(_ chases: [ChaseRecord], year: Int, timeZone: TimeZone = .current) -> [ChaseRecord] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return chases.filter { cal.component(.year, from: $0.start) == year }.sorted { $0.start < $1.start }
    }

    public static func totals(year: Int, chases list: [ChaseRecord], marks: [ChaseMark], recoveries: [RecoveryRecord],
                              timeZone: TimeZone = .current) -> SeasonTotals {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let cs = chases(list, year: year, timeZone: timeZone)
        let sums = cs.compactMap(\.summary)
        var states: [String] = []
        for s in sums.flatMap(\.states) where !states.contains(s) { states.append(s) }
        let inside = sums.flatMap(\.warningsInside)
        return SeasonTotals(
            year: year, chases: cs.count, miles: sums.map(\.miles).reduce(0, +), hours: sums.map(\.hours).reduce(0, +),
            drivingHours: sums.map(\.drivingHours).reduce(0, +), tornadoes: cs.map(\.tornadoCount).reduce(0, +),
            largestHailInches: cs.compactMap(\.largestHailInches).max(), warningsInside: inside.count,
            tornadoWarningsInside: inside.filter { $0.event == "Tornado Warning" }.count, warningMinutes: inside.map(\.minutes).reduce(0, +),
            states: states, counties: Set(sums.flatMap(\.counties)).count, fuelCost: cs.map(\.fuelCost).reduce(0, +),
            totalCost: cs.map(\.totalCost).reduce(0, +), gallons: cs.map(\.gallons).reduce(0, +),
            marks: marks.filter { cal.component(.year, from: $0.time) == year }.count,
            recoveries: recoveries.filter { cal.component(.year, from: $0.start) == year }.count,
            kestrelReadings: cs.map(\.kestrel.count).reduce(0, +))
    }

    /// Squares of `size` degrees with how many miles were driven in each.
    public static func heat(_ tracks: [[TrackPoint]], size: Double = 0.2) -> [HeatCell] {
        var counts: [String: (Int, Int, Int)] = [:]
        for track in tracks {
            for p in ReportMatcher.sample(track, everyMiles: 1) {
                let i = Int((p.lat / size).rounded(.down)), j = Int((p.lon / size).rounded(.down))
                let k = "\(i),\(j)"
                counts[k] = (i, j, (counts[k]?.2 ?? 0) + 1)
            }
        }
        return counts.values.map { HeatCell(lat: (Double($0.0) + 0.5) * size, lon: (Double($0.1) + 0.5) * size, size: size, count: $0.2) }
            .sorted { $0.count > $1.count }
    }

    /// The same squares from saved routes (each chase's summary route). Counts about one per mile.
    public static func heat(routes: [[GeoPoint]], size: Double = 0.2) -> [HeatCell] {
        var counts: [String: (Int, Int, Int)] = [:]
        for route in routes {
            var last: GeoPoint?
            for p in route {
                if let l = last, Geo.distanceMiles(l, p) < 0.95 { continue }
                last = p
                let i = Int((p.lat / size).rounded(.down)), j = Int((p.lon / size).rounded(.down))
                let k = "\(i),\(j)"
                counts[k] = (i, j, (counts[k]?.2 ?? 0) + 1)
            }
        }
        return counts.values.map { HeatCell(lat: (Double($0.0) + 0.5) * size, lon: (Double($0.1) + 0.5) * size, size: size, count: $0.2) }
            .sorted { $0.count > $1.count }
    }

    /// A route thinned for drawing (about one point every `everyMiles`).
    public static func thinRoute(_ track: [TrackPoint], everyMiles: Double = 0.25) -> [GeoPoint] {
        ReportMatcher.sample(track, everyMiles: everyMiles).map(\.point)
    }
}
