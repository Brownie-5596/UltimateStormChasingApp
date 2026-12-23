import Foundation
import StormRadioCore

/// Your rules and the known hazards worked out for one network: which roads are blocked, which are slower, and why.
public struct RoadConditions: Sendable {
    public let rules: RoadRules
    public let hazards: RoadHazards
    public let now: Date
    /// Mud is known (checked and current).
    let mudKnown: Bool
    /// Edge → what's there. Only edges a hazard touches.
    let touched: [Int32: Touch]
    /// Nov 1 – Apr 30: seasonal roads are taken as closed.
    let seasonalClosed: Bool

    struct Touch: Hashable, Sendable {
        var blocked = false
        var slow = 1.0
        var items: [Int] = []
    }

    public init(network: RoadNetwork, rules: RoadRules = RoadRules(), hazards: RoadHazards = .unknown, now: Date) {
        self.rules = rules
        self.hazards = hazards
        self.now = now
        mudKnown = hazards.check(.mud).isCurrent
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Chicago") ?? .current
        seasonalClosed = [11, 12, 1, 2, 3, 4].contains(cal.component(.month, from: now))
        var t: [Int32: Touch] = [:]
        for (i, item) in hazards.items.enumerated() {
            for e in Self.edges(of: item, in: network) {
                var x = t[Int32(e)] ?? Touch()
                switch item.effect {
                case .blocks: x.blocked = true
                case .slows(let f): x.slow = max(x.slow, f)
                case .mention: break
                }
                x.items.append(i)
                t[Int32(e)] = x
            }
        }
        touched = t
    }

    /// The roads a hazard is about. Lines are followed along the road, so a road that only crosses a closed highway
    /// stays open.
    static func edges(of item: RoadHazards.Item, in net: RoadNetwork) -> Set<Int> {
        var out = Set<Int>()
        for line in item.lines {
            if line.count == 1, let s = net.snap(line[0], meters: 80) { out.insert(s.edge) }
            guard line.count >= 2 else { continue }
            var hits: [Int: Int] = [:]
            for i in 0..<(line.count - 1) {
                let a = line[i], b = line[i + 1], miles = Geo.distanceMiles(a, b)
                guard miles > 0 else { continue }
                let bearing = Geo.bearing(from: a, to: b), n = max(1, Int((miles / 0.04).rounded(.up)))
                for k in 0..<n {
                    let f = (Double(k) + 0.5) / Double(n)
                    let p = GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f)
                    let along = net.snap(p, meters: 60, heading: bearing) { e in
                        // Parallel to the closure within 30°.
                        let l = net.line(edge: e)
                        guard let f = l.first, let g = l.last, f != g else { return true }
                        let d = abs((Geo.bearing(from: f, to: g) - bearing).truncatingRemainder(dividingBy: 180))
                        return min(d, 180 - d) <= 30 || l.count > 2
                    }
                    if let along {
                        let d = abs((along.bearing - bearing).truncatingRemainder(dividingBy: 180))
                        if min(d, 180 - d) <= 30 { hits[along.edge, default: 0] += 1 }
                    }
                }
            }
            // Every road the line runs along for a good part of its length, or for 0.1 mile.
            for (e, n) in hits where Double(n) * 0.04 >= min(0.1, net.miles(edge: e) * 0.3) { out.insert(e) }
        }
        if let p = item.point, item.lines.isEmpty {
            let same = item.wayID.flatMap { w in net.snap(p, meters: 250) { net.way(edge: $0) == w } }
            if let s = same ?? net.snap(p, meters: 60) { out.insert(s.edge) }
        }
        for area in item.areas {
            guard let b = Geo.bounds(area.outer) else { continue }
            for e in net.edges(south: b.minLat, west: b.minLon, north: b.maxLat, east: b.maxLon) where !out.contains(e) {
                if net.line(edge: e).contains(where: { Geo.contains(area, $0) }) { out.insert(e) }
            }
        }
        return out
    }

    /// Miles per hour you'd really drive a road: never above the posted limit.
    public func mph(_ net: RoadNetwork, _ e: Int) -> Double {
        let usual: Double
        switch net.kind(edge: e) {
        case .motorway: usual = 70
        case .trunk: usual = 63
        case .primary: usual = 60
        case .secondary, .tertiary: usual = 55
        case .unclassified, .road: usual = 45
        case .residential: usual = 25
        case .livingStreet, .track: usual = 15
        case .motorwayLink, .trunkLink, .primaryLink, .secondaryLink, .tertiaryLink: usual = 35
        }
        var v = net.postedMPH(edge: e).map(Double.init) ?? usual
        switch net.surface(edge: e) {
        case .paved: break
        case .gravel: v = min(v, rules.gravelMPH)
        case .dirt: v = min(v, rules.dirtMPH)
        case .trail, .minmaint: v = min(v, 12)
        case .unknown: v = min(v, rules.unknownMPH)
        }
        return max(5, v)
    }

    /// Why a road can't be used, or nil.
    public func blocked(_ net: RoadNetwork, _ e: Int) -> String? {
        if let t = touched[Int32(e)], t.blocked {
            return t.items.map { hazards.items[$0] }.first { $0.effect == .blocks }?.title ?? "Closed"
        }
        let f = net.flags(edge: e)
        if f.contains(.closed) { return "You marked it closed" }
        if f.contains(.privateRoad) { return "Private road" }
        if f.contains(.gate) { return "Gate" }
        if f.contains(.ford) { return "Low-water crossing" }
        if f.contains(.seasonal), seasonalClosed { return "Seasonal road" }
        if f.contains(.impassableWhenWet), !(mudKnown) { return "You marked it impassable when wet" }
        switch net.surface(edge: e) {
        case .trail, .minmaint: return rules.minimumMaintenance ? nil : "Minimum maintenance or 4WD trail"
        case .dirt: return rules.dirt == .never ? "Dirt road" : nil
        default: return nil
        }
    }

    /// Seconds to drive a road, or nil if it's blocked.
    func seconds(_ net: RoadNetwork, _ e: Int) -> Double? {
        guard blocked(net, e) == nil else { return nil }
        var s = net.miles(edge: e) / mph(net, e) * 3600 * (touched[Int32(e)]?.slow ?? 1)
        // Slowing and looking at a junction.
        s += 2
        if net.flags(edge: e).contains(.railBusy) { s += rules.busyRailSeconds }
        return s
    }

    /// How much worse than its drive time a road is when choosing (1 = pavement).
    func dislike(_ net: RoadNetwork, _ e: Int) -> Double {
        switch net.surface(edge: e) {
        case .paved: return 1
        case .gravel: return 1.15
        case .unknown: return 1.5
        case .dirt: return rules.dirt == .always || mudKnown ? 1.3 : 4
        case .trail, .minmaint: return 6
        }
    }
}
