import Foundation
import StormRadioCore
import MapCore

/// "Last gas for 62 miles." Works out the gap to the next gas station ahead by road.
public enum LastGas {
    public enum Warning: Hashable, Sendable {
        /// A station is coming up and the next one after it is far.
        case last(station: PlaceItem, miles: Double, gap: Double, atLeast: Bool)
        /// You're already past the last one.
        case none(gap: Double, atLeast: Bool, next: PlaceItem?)
        /// The next one is farther than what's left in the tank.
        case range(next: PlaceItem?, gap: Double, left: Double)
    }

    /// A station counts unless you marked it closed or its hours say it will be closed when you get there. Unknown
    /// hours count, and the warning says they're unknown.
    public static func usable(_ s: PlaceItem, mark: StationMark?, miles: Double, speedMPH: Double, now: Date) -> Bool {
        if mark?.tags.contains(.closed) == true { return false }
        let arrive = now.addingTimeInterval(miles / max(30, speedMPH) * 3600)
        return s.openState(at: arrive)?.isOpen ?? true
    }

    /// `approach`: how close to the last station the warning comes. `rangeLeft`: miles left in the tank, if known.
    public static func evaluate(_ ahead: FuelGraph.Ahead, station: (String) -> PlaceItem?, mark: (String) -> StationMark?,
                                speedMPH: Double, now: Date, threshold: Double, rangeLeft: Double? = nil,
                                approach: Double = 6) -> Warning? {
        let list = ahead.stations.compactMap { f -> (PlaceItem, Double)? in
            guard let s = station(f.stationID), usable(s, mark: mark(f.stationID), miles: f.miles, speedMPH: speedMPH, now: now) else { return nil }
            return (s, f.miles)
        }
        // Past here nothing is known (the edge of the files, or of the search).
        let horizon = min(ahead.searchedMiles, ahead.dataEndsMiles ?? .infinity)
        let known = list.filter { $0.1 <= horizon }

        if let left = rangeLeft {
            let next = list.first
            if let next, next.1 > left { return .range(next: next.0, gap: next.1, left: left) }
            if next == nil, horizon > left { return .range(next: nil, gap: horizon, left: left) }
        }
        guard let first = known.first else {
            // Nothing before the horizon. A station past a state line might be nearer by a road that isn't in the files,
            // so only the part that's known is claimed.
            return horizon >= threshold ? .none(gap: horizon, atLeast: true, next: nil) : nil
        }
        if first.1 >= threshold { return .none(gap: first.1, atLeast: false, next: first.0) }
        for (i, s) in known.enumerated() where s.1 <= approach {
            let more = i + 1 < known.count
            let gap = (more ? known[i + 1].1 : horizon) - s.1
            if gap >= threshold { return .last(station: s.0, miles: s.1, gap: gap, atLeast: !more) }
        }
        return nil
    }

    static func round(_ miles: Double) -> Int { Int(miles.rounded(.down)) }

    /// `nearest`: the closest station in any direction, straight line, for when there's none ahead.
    public static func alert(_ w: Warning, nearest: (station: PlaceItem, miles: Double, bearing: Double)? = nil, now: Date = Date()) -> DrivingAlert {
        func hours(_ s: PlaceItem) -> String { s.openState(at: now) == nil ? ", hours unknown" : "" }
        func otherwise(_ except: PlaceItem?) -> String {
            guard let n = nearest, n.station.id != except?.id else { return "" }
            return " The nearest is \(spoken(n.station)), \(max(1, Int(n.miles.rounded()))) miles \(Compass.name(for: n.bearing))\(hours(n.station))."
        }
        switch w {
        case .last(let s, let miles, let gap, let atLeast):
            let g = round(gap)
            return DrivingAlert(id: "places.gas.last|\(s.id)", title: "Last gas for \(atLeast ? "at least " : "")\(g) mi · \(s.title), \(AheadOfMe.shortDistance(miles))",
                                spoken: "Last gas for \(atLeast ? "at least " : "")\(g) miles: \(spoken(s)), \(AheadOfMe.spokenDistance(miles))\(hours(s)).",
                                miles: miles, systemImage: "fuelpump.fill", color: "#FF9500", priority: 2, layerID: PlacesInfo.gas)
        case .none(let gap, let atLeast, let next):
            let g = round(gap)
            return DrivingAlert(id: "places.gas.none|\(next?.id ?? "end")", title: "No gas ahead for \(atLeast ? "at least " : "")\(g) mi",
                                spoken: "No gas ahead for \(atLeast ? "at least " : "")\(g) miles." + (next.map { " Next is \(spoken($0))\(hours($0))." } ?? "") + otherwise(next),
                                miles: gap, systemImage: "fuelpump.slash", color: "#FF9500", priority: 2, layerID: PlacesInfo.gas)
        case .range(let next, let gap, let left):
            let g = round(gap), l = max(0, round(left))
            let where_ = next.map { "The next gas ahead is \(spoken($0)), \(g) miles\(hours($0))." } ?? "There is no gas ahead for at least \(g) miles."
            return DrivingAlert(id: "places.gas.range|\(next?.id ?? "end")", title: "Next gas may be past your range · \(g) mi",
                                spoken: "Check your fuel. \(where_) You have about \(l) miles left by your tank range." + otherwise(next),
                                miles: gap, systemImage: "fuelpump.exclamationmark", color: "#FF3B30", priority: 3, layerID: PlacesInfo.gas)
        }
    }

    /// "Cenex in Towner", without letters the voice would stumble on.
    static func spoken(_ s: PlaceItem) -> String {
        s.titleAndTown.replacingOccurrences(of: "&", with: "and").replacingOccurrences(of: "#", with: "number ")
    }

    /// Miles since the fill-up from the GPS track. Gaps in the track are bridged in a straight line, so it's a bit low.
    public static func milesDriven(_ points: [GeoPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }
    }
}
