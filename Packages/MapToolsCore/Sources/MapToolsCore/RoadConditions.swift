import Foundation
import StormRadioCore

/// Your rules and the known hazards worked out for one network: which roads are blocked, which are slower, and why.
public struct RoadConditions: Sendable {
    public let rules: RoadRules
    public let hazards: RoadHazards
    public let now: Date
    /// Mud is known (checked and current).
    let mudKnown: Bool
    /// Closures and other blocks that couldn't (fully) be put on a road here. They're said with every route.
    public let unplaced: [RoadHazards.Item]
    /// Water marks where roads cross and the file doesn't say which is the lower one.
    let twoLevels: [RoadHazards.Item]
    /// Edge → what's there. Only edges a hazard touches.
    private(set) var touched: [Int32: Touch]
    /// Edge → where on it you marked water.
    public private(set) var water: [Int32: [RoadWater]] = [:]
    /// Nov 1 – Apr 30: seasonal roads are taken as closed.
    let seasonalClosed: Bool
    /// Per node: two separate ways out of it on roads you'd use. False on dead-end roads of any length, and in areas
    /// with a single road in.
    private(set) var through: [Bool]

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
        var t: [Int32: Touch] = [:], lost: [RoadHazards.Item] = [], wet: [Int32: [RoadWater]] = [:], both: [RoadHazards.Item] = []
        for (i, item) in hazards.items.enumerated() {
            var found = Self.roads(of: item, in: network)
            // Near a state line the same road is in both states' files. What's true for one copy is true for the other.
            if !item.lines.isEmpty || item.point != nil { found.edges = network.withCopies(found.edges) }
            if !found.complete, item.kind == .closures || item.kind == .flooding, item.effect != .mention { lost.append(item) }
            if found.unsure { both.append(item) }
            if item.kind == .flooding, item.effect == .blocks, let p = item.point {
                for e in found.edges {
                    guard let s = network.snap(p, meters: 300, allow: { $0 == e }) else { continue }
                    wet[Int32(e), default: []].append(RoadWater(title: item.title, point: s.point, fraction: s.fraction, item: i))
                }
            }
            for e in found.edges {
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
        water = wet
        unplaced = lost
        twoLevels = both
        let (r, known, winter) = (rules, mudKnown, seasonalClosed)
        through = Self.throughNodes(network) { e in
            t[Int32(e)]?.blocked != true && Self.usable(network, e, rules: r, mudKnown: known, seasonalClosed: winter)
        }
    }

    /// The same rules with no reports at all: only for saying what a report made the route avoid.
    var withoutReports: RoadConditions {
        var c = self
        c.touched = [:]
        c.water = [:]
        return c
    }

    /// A gate closes farm tracks and small roads. On a highway or its ramps it's a snow gate, open until someone reports
    /// the road closed.
    private static func gateCloses(_ net: RoadNetwork, _ e: Int) -> Bool {
        guard net.flags(edge: e).contains(.gate) else { return false }
        switch net.kind(edge: e) {
        case .motorway, .trunk, .primary, .secondary, .motorwayLink, .trunkLink, .primaryLink, .secondaryLink: return false
        default: return net.highways(edge: e).isEmpty
        }
    }

    /// Marks the nodes that can't be cut off by losing one road: the part of the network where every road lies on a loop,
    /// counting roads that leave the downloaded area as joined to each other out there.
    static func throughNodes(_ net: RoadNetwork, usable: (Int) -> Bool) -> [Bool] {
        let n = net.nodeCount, outside = n
        guard n > 0 else { return [] }
        let open = (0..<n).filter { net.openEnd[$0] }
        func id(_ x: Int) -> Int { net.openEnd[x] ? outside : x }
        let ok = (0..<net.edgeCount).map(usable)
        // Depth-first search without recursion (Tarjan's bridges). low[x] = the earliest node x's branch loops back to.
        var order = [Int32](repeating: 0, count: n + 1), low = order, next: Int32 = 1
        var group = [Int32](repeating: -1, count: n + 1), groups: Int32 = 0, sizes: [Int] = []
        var pending: [Int32] = []
        struct Frame { var node: Int; var via: Int; var openAt: Int; var edgeAt: Int }
        for root in [outside] + Array(0..<n) where order[root] == 0 && (root == outside || !net.openEnd[root]) {
            order[root] = next; low[root] = next; next += 1
            var stack = [Frame(node: root, via: -1, openAt: 0, edgeAt: 0)]
            pending.append(Int32(root))
            while let f = stack.last {
                let x = f.node, k = stack.count - 1
                // The outside node's roads are those of every open end.
                let real = x == outside ? (f.openAt < open.count ? open[f.openAt] : -1) : x
                if real >= 0, Int(net.start[real]) + f.edgeAt < Int(net.start[real + 1]) {
                    stack[k].edgeAt += 1
                    let e = Int(net.adjacent[Int(net.start[real]) + f.edgeAt])
                    guard ok[e], e != f.via else { continue }
                    let y = id(net.other(e, from: real))
                    if y == x { continue }
                    if order[y] == 0 {
                        order[y] = next; low[y] = next; next += 1
                        pending.append(Int32(y))
                        stack.append(Frame(node: y, via: e, openAt: 0, edgeAt: 0))
                    } else { low[x] = min(low[x], order[y]) }
                    continue
                }
                if x == outside, f.openAt + 1 < open.count { stack[k].openAt += 1; stack[k].edgeAt = 0; continue }
                stack.removeLast()
                if let p = stack.last?.node { low[p] = min(low[p], low[x]) }
                if low[x] == order[x] {
                    var size = 0
                    while let m = pending.popLast() { group[Int(m)] = groups; size += 1; if Int(m) == x { break } }
                    sizes.append(size); groups += 1
                }
            }
        }
        // The main part, plus whatever is joined to the roads leaving the area.
        let main = Int32(sizes.indices.max { sizes[$0] < sizes[$1] } ?? 0), out = open.isEmpty ? main : group[outside]
        return (0..<n).map { let g = group[id($0)]; return g == main || g == out }
    }

    /// Same answer as `blocked` == nil for the road's own facts, without the words.
    private static func usable(_ net: RoadNetwork, _ e: Int, rules: RoadRules, mudKnown: Bool, seasonalClosed: Bool) -> Bool {
        let f = net.flags(edge: e)
        if !f.isDisjoint(with: [.closed, .privateRoad, .ford]) || gateCloses(net, e) { return false }
        if f.contains(.seasonal), seasonalClosed { return false }
        if f.contains(.impassableWhenWet), !mudKnown { return false }
        switch net.surface(edge: e) {
        case .trail, .minmaint: return rules.minimumMaintenance
        case .dirt: return rules.dirt != .never
        default: return true
        }
    }

    /// The roads a hazard is about. Lines are followed along the road, so a road that only crosses a closed highway
    /// stays open.
    static func roads(of item: RoadHazards.Item, in net: RoadNetwork) -> HazardRoads.Found {
        guard let road = item.road else {
            if item.kind == .flooding, item.lines.isEmpty, item.areas.isEmpty, let p = item.point {
                let on = RoadWater.roads(at: p, in: net)
                // No road right there though there are roads around: it's said. Farther off, it's not in the loaded roads.
                return .init(edges: on.edges, complete: !on.edges.isEmpty || net.snap(p, meters: 1700) == nil, unsure: on.unsure)
            }
            return .init(edges: edges(of: item, in: net))
        }
        var out = HazardRoads(net: net).find(item, road: road)
        if !item.areas.isEmpty { out.edges.formUnion(edges(in: item.areas, of: net)) }
        return out
    }

    /// A hazard that doesn't name its road: by place only.
    static func edges(of item: RoadHazards.Item, in net: RoadNetwork) -> Set<Int> {
        var out = edges(in: item.areas, of: net)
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
        return out
    }

    /// Every road with a part inside. Long straight roads are also looked at between their ends.
    static func edges(in areas: [GeoPolygon], of net: RoadNetwork) -> Set<Int> {
        var out = Set<Int>()
        for area in areas {
            guard let b = Geo.bounds(area.outer) else { continue }
            for e in net.edges(south: b.minLat, west: b.minLon, north: b.maxLat, east: b.maxLon) where !out.contains(e) {
                let l = net.line(edge: e)
                var isIn = l.contains { Geo.contains(area, $0) }
                for (a, b) in zip(l, l.dropFirst()) where !isIn {
                    let n = Int(Geo.distanceMiles(a, b) / 0.25)
                    for k in 0..<n where !isIn {
                        let f = Double(k + 1) / Double(n + 1)
                        isIn = Geo.contains(area, GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f))
                    }
                }
                if isIn { out.insert(e) }
            }
        }
        return out
    }

    /// What to say wasn't checked: what the sources couldn't check, and closures that aren't on any road here.
    public var gaps: [String] {
        var out = hazards.gaps(now: now, kinds: RoadHazards.Kind.allCases)
        let titles = unplaced.map(\.title).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        for t in titles.prefix(4) { out.append("Not (all) found on this app's roads, so a route may use it: \(t).") }
        if titles.count > 4 { out.append("\(titles.count - 4) more closures weren't found on this app's roads.") }
        for i in twoLevels { out.append("\(i.title): roads cross there at different levels, and the app can't tell which one is lower. Both count as closed.") }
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
        if Self.gateCloses(net, e) { return "Gate" }
        if f.contains(.ford) { return "Low-water crossing" }
        if f.contains(.seasonal), seasonalClosed { return "Seasonal road" }
        if f.contains(.impassableWhenWet), !(mudKnown) { return "You marked it impassable when wet" }
        switch net.surface(edge: e) {
        case .trail, .minmaint: return rules.minimumMaintenance ? nil : "Minimum maintenance or 4WD trail"
        case .dirt: return rules.dirt == .never ? "Dirt road" : nil
        default: return nil
        }
    }

    private func isUsable(_ net: RoadNetwork, _ e: Int) -> Bool {
        Self.usable(net, e, rules: rules, mudKnown: mudKnown, seasonalClosed: seasonalClosed)
    }

    /// Seconds to drive a road, or nil if it's blocked.
    /// `leaving`: you start at its water mark (`mayLeave`).
    func seconds(_ net: RoadNetwork, _ e: Int, leaving: Bool = false) -> Double? {
        guard leaving || touched[Int32(e)]?.blocked != true, isUsable(net, e) else { return nil }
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
