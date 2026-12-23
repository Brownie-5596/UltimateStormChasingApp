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
        // Pumps for boats and trucks, named as such, that are still in the files.
        if s.title.range(of: #"\bmarina\b|\(trucks?\)|\bdiesel pumps?$|\btrucking\b|\(private\)"#, options: [.regularExpression, .caseInsensitive]) != nil { return false }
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
        // With no next station to name, only what every road ahead shows can be claimed.
        // Where every road just ends there's nothing to claim at all.
        let openHorizon = ahead.roadsEnd ? 0 : min(horizon, ahead.anyEndMiles ?? .infinity)
        let known = list.filter { $0.1 <= horizon }

        if let left = rangeLeft {
            let next = list.first
            // Past the known part there may be a nearer station that isn't in the files.
            if let next, next.1 > left, next.1 <= horizon { return .range(next: next.0, gap: next.1, left: left) }
            if next.map({ $0.1 > horizon }) ?? true, openHorizon > left, openHorizon >= 10 { return .range(next: nil, gap: openHorizon, left: left) }
        }
        guard let first = known.first else {
            // Nothing before the horizon. A station past a state line might be nearer by a road that isn't in the files,
            // so only the part that's known is claimed.
            return openHorizon >= threshold ? .none(gap: openHorizon, atLeast: true, next: nil) : nil
        }
        if first.1 >= threshold { return .none(gap: first.1, atLeast: false, next: first.0) }
        for (i, s) in known.enumerated() where s.1 <= approach {
            let more = i + 1 < known.count
            let gap = (more ? known[i + 1].1 : openHorizon) - s.1
            if gap >= threshold { return .last(station: s.0, miles: s.1, gap: gap, atLeast: !more) }
        }
        return nil
    }

    static func round(_ miles: Double) -> Int { Int(miles.rounded(.down)) }

    /// The closest usable station by road, whichever way.
    public struct Nearest: Hashable, Sendable {
        public var station: PlaceItem
        /// Road miles.
        public var miles: Double
        public var behind: Bool
        /// A road leaves the known part before this, so there may be a nearer one.
        public var maybeNearer: Bool

        public init(station: PlaceItem, miles: Double, behind: Bool, maybeNearer: Bool = false) {
            self.station = station; self.miles = miles; self.behind = behind; self.maybeNearer = maybeNearer
        }
    }

    public static func nearest(_ a: FuelGraph.Ahead, usable: (String, Double) -> PlaceItem?) -> Nearest? {
        let edge = min(a.dataEndsMiles ?? .infinity, a.dataEndsBehindMiles ?? .infinity)
        func first(_ list: [FuelGraph.Found], behind: Bool) -> Nearest? {
            for x in list { if let s = usable(x.stationID, x.miles) { return Nearest(station: s, miles: x.miles, behind: behind, maybeNearer: x.miles > edge) } }
            return nil
        }
        let f = first(a.stations, behind: false), b = first(a.behind, behind: true)
        guard let f, let b else { return f ?? b }
        return b.miles < f.miles ? b : f
    }

    static func milesText(_ n: Int) -> String { n == 1 ? "1 mile" : "\(n) miles" }

    /// `id`: the stretch without gas this is about, the same from the first warning until the next gas, so it's said once.
    public static func alert(_ w: Warning, nearest: Nearest? = nil, id: String? = nil, now: Date = Date()) -> DrivingAlert {
        func hours(_ s: PlaceItem) -> String { s.openState(at: now) == nil ? ", hours unknown" : "" }
        func otherwise(_ except: PlaceItem?) -> String {
            guard let n = nearest, n.station.id != except?.id else { return "" }
            return " The nearest \(n.maybeNearer ? "I know of " : "")by road is \(spoken(n.station)), \(milesText(max(1, Int(n.miles.rounded(.up)))))\(n.behind ? " behind you" : "")\(hours(n.station))."
        }
        // Posted hours often don't hold on a holiday, so say so whenever a station is named.
        func holiday(_ s: PlaceItem?...) -> String {
            guard let p = s.compactMap({ $0 }).first, let day = OpeningHours.holiday(on: now, timeZone: p.timeZone) else { return "" }
            return " It's \(day), so stations may be closed."
        }
        switch w {
        case .last(let s, let miles, let gap, let atLeast):
            let g = round(gap)
            return DrivingAlert(id: id ?? "places.gas.gap|\(s.id)", title: "Last gas for \(atLeast ? "at least " : "")\(g) mi · \(s.title), \(AheadOfMe.shortDistance(miles))",
                                spoken: "Last gas for \(atLeast ? "at least " : "")\(milesText(g)): \(spoken(s)), \(AheadOfMe.spokenDistance(miles))\(hours(s)).\(holiday(s))",
                                miles: miles, systemImage: "fuelpump.fill", color: "#FF9500", priority: 2, layerID: PlacesInfo.gas)
        case .none(let gap, let atLeast, let next):
            let g = round(gap)
            return DrivingAlert(id: id ?? "places.gas.gap|\(next?.id ?? "end")", title: "No gas ahead for \(atLeast ? "at least " : "")\(g) mi",
                                spoken: "No gas ahead for \(atLeast ? "at least " : "")\(milesText(g))." + (next.map { " Next is \(spoken($0))\(hours($0))." } ?? "")
                                    + otherwise(next) + holiday(next, nearest?.station),
                                miles: gap, systemImage: "fuelpump.slash", color: "#FF9500", priority: 2, layerID: PlacesInfo.gas)
        case .range(let next, let gap, let left):
            let g = round(gap), l = max(0, round(left))
            let where_ = next.map { "The next gas ahead is \(spoken($0)), \(g < 1 ? "less than a mile" : milesText(g))\(hours($0))." } ?? "There is no gas ahead for at least \(milesText(g))."
            return DrivingAlert(id: id ?? "places.gas.range|\(next?.id ?? "end")", title: "Next gas may be past your range · \(g) mi",
                                spoken: "Check your fuel gauge. \(where_) \(l < 1 ? "By your tank range you may be out of gas." : "By your tank range you have at most \(milesText(l)) left.")" + otherwise(next)
                                    + holiday(next, nearest?.station),
                                miles: gap, systemImage: "fuelpump.exclamationmark", color: "#FF3B30", priority: 3, layerID: PlacesInfo.gas)
        }
    }

    /// "Cenex in Towner", without letters the voice would stumble on. A town with its name in more than one language is
    /// said in the first.
    static func spoken(_ s: PlaceItem) -> String {
        s.titleAndTown.components(separatedBy: " / ")[0].replacingOccurrences(of: "&", with: "and").replacingOccurrences(of: "#", with: "number ")
    }

    /// A fill-up older than this doesn't count any more: he has surely fueled since without tapping.
    public static let fillUpLasts: TimeInterval = 3 * 86400

    /// Miles since the fill-up from the GPS track. Gaps in the track are bridged in a straight
    /// line, so it's low, and what's left in the tank is "at most".
    public static func milesDriven(_ points: [GeoPoint]) -> Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + Geo.distanceMiles($1.0, $1.1) }
    }
}
