import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// What the card buttons open: `places:station?id=…`, `places:pulloff?id=…`, `places:new?lat=…&lon=…&name=…`, `places:who`.
public enum PlacesRoute: Hashable, Sendable {
    case station(String)
    case pullOff(String)
    case newPullOff(GeoPoint, name: String)
    case whoToCall

    public var route: String {
        var c = URLComponents()
        switch self {
        case .station(let id): c.path = "station"; c.queryItems = [.init(name: "id", value: id)]
        case .pullOff(let id): c.path = "pulloff"; c.queryItems = [.init(name: "id", value: id)]
        case .newPullOff(let p, let name):
            c.path = "new"
            c.queryItems = [.init(name: "lat", value: String(format: "%.6f", p.lat)), .init(name: "lon", value: String(format: "%.6f", p.lon)),
                            .init(name: "name", value: name)]
        case .whoToCall: c.path = "who"
        }
        return "\(PlacesInfo.moduleID):\(c.string ?? "")"
    }

    /// From the part after "places:".
    public init?(routeID: String) {
        guard let c = URLComponents(string: routeID) else { return nil }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        switch c.path {
        case "station": guard let id = q["id"] else { return nil }; self = .station(id)
        case "pulloff": guard let id = q["id"] else { return nil }; self = .pullOff(id)
        case "new":
            guard let la = q["lat"].flatMap(Double.init), let lo = q["lon"].flatMap(Double.init) else { return nil }
            self = .newPullOff(GeoPoint(lat: la, lon: lo), name: q["name"] ?? "")
        case "who": self = .whoToCall
        default: return nil
        }
    }
}

public enum PlaceCards {
    typealias Row = MapDetailCard.Row

    /// "Open, closes in 45 min", "Closed, opens in 6 hr", "Hours unknown".
    public static func openText(_ p: PlaceItem, now: Date) -> String {
        guard let st = p.openState(at: now) else { return "Hours unknown" }
        switch st {
        case .open(let left):
            if let left { return "Open, closes in \(OpeningHours.spanText(left))" }
            return p.h.flatMap(OpeningHours.init)?.always == true ? "Open 24 hours" : "Open"
        case .closed(let next): return next.map { "Closed, opens in \(OpeningHours.spanText($0))" } ?? "Closed"
        }
    }

    /// The hours rows shared by every card: the state now, the listed hours, where they come from, and a holiday note.
    static func hoursRows(_ p: PlaceItem, now: Date) -> [Row] {
        var rows = [Row("Now", openText(p, now: now))]
        if let h = p.h { rows.append(Row("Listed hours", h)) }
        if let hs = p.hs { rows.append(Row("Hours from", hs)) }
        if let day = OpeningHours.holiday(on: now, timeZone: p.timeZone) { rows.append(Row("Today is \(day)", "Hours may be different")) }
        return rows
    }

    static func distanceRow(_ p: GeoPoint, you: MapYou) -> [Row] { you.distanceText(to: p).map { [Row("Distance", $0)] } ?? [] }

    public static func gas(_ p: PlaceItem, mark: StationMark?, now: Date = Date(), you: MapYou = .shared) -> MapDetailCard {
        let closedForGood = mark?.tags.contains(.closed) == true
        var rows = distanceRow(p.point, you: you)
        if closedForGood { rows.append(Row("Your mark", "Closed for good")) } else { rows += hoursRows(p, now: now) }
        rows.append(Row("Pay at the pump", PayAtPump.of(p, mark: mark).text))
        if mark?.tags.contains(.oldPumps) == true { rows.append(Row("Pumps", "Old pumps (your mark)")) }
        rows.append(Row("Diesel", p.diesel.map { $0 ? "Yes" : "No" } ?? "Unknown"))
        if p.cw == 1 { rows.append(Row("Car wash", "Yes")) }
        if let s = p.s { rows.append(Row("Source", s)) }
        if let n = mark?.note, !n.isEmpty { rows.append(Row("Your note", n)) }
        let spoken = "\(LastGas.spoken(p)). \(closedForGood ? "You marked it closed" : openText(p, now: now)). Pay at the pump: \(payWord(p, mark))."
        return MapDetailCard(id: "gas:\(p.id)", title: p.title, subtitle: [p.b == p.title ? nil : p.b, p.t].compactMap { $0 }.joined(separator: " · "),
                             systemImage: "fuelpump.fill", color: closedForGood ? MapColors.red : openColor(p, now: now), rows: rows,
                             actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p.point)),
                                       .init("Mark this station", systemImage: "pencil", .route(PlacesRoute.station(p.id).route)),
                                       .init("Read aloud", systemImage: "speaker.wave.2", .speak(spoken))],
                             layerID: PlacesInfo.gas)
    }

    static func payWord(_ p: PlaceItem, _ mark: StationMark?) -> String {
        switch PayAtPump.of(p, mark: mark) {
        case .yours, .mapped: return "yes"
        case .likely: return "likely"
        case .insideOnly: return "no, pay inside"
        case .unknown: return "unknown"
        }
    }

    static func openColor(_ p: PlaceItem, now: Date) -> String {
        guard let st = p.openState(at: now) else { return MapColors.gray }
        return st.isOpen ? MapColors.green : MapColors.red
    }

    public static func cover(_ p: PlaceItem, truckInches: Double, sturdy: (item: PlaceItem, miles: Double, bearing: Double)?,
                             now: Date = Date(), you: MapYou = .shared) -> MapDetailCard {
        let c = Clearance.check(p.clearanceFeet, truckInches: truckInches)
        var rows = distanceRow(p.point, you: you)
        if p.kind == .gas { rows.append(Row("Cover", p.cn == 1 ? "Gas canopy (on the map)" : "Gas canopy likely, not confirmed")) }
        rows.append(Row("Clearance", c.text(truckInches: truckInches)))
        rows += hoursRows(p, now: now)
        if let ac = p.ac ?? accessNote(p) { rows.append(Row("Access", ac)) }
        if let s = sturdy {
            rows.append(Row("Tornado? Go inside", "\(s.item.titleAndTown), \(AheadOfMe.shortDistance(s.miles)) \(Compass.abbreviation(for: s.bearing))"))
        }
        return MapDetailCard(id: "cover:\(p.id)", title: p.title, subtitle: [p.what, p.t].compactMap { $0 }.joined(separator: " · "),
                             systemImage: coverSymbol(p.kind), color: clearanceColor(c), rows: rows,
                             text: "\(PlacesInfo.overpassNote) A roof helps with hail falling straight down, not hail blown sideways.",
                             actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p.point))],
                             layerID: PlacesInfo.shelter)
    }

    /// A roof on the map says nothing about whose it is.
    public static func accessNote(_ p: PlaceItem) -> String? {
        p.kind == .roof ? "May be private or in use: not checked" : p.kind == .covered ? "May be private: not checked" : nil
    }

    public static func coverSymbol(_ k: PlaceItem.Kind?) -> String {
        switch k {
        case .gas: return "umbrella.fill"
        case .garage: return "parkingsign"
        case .carwash: return "drop.fill"
        case .covered: return "car.fill"
        case .roof: return "house.fill"
        case .storm: return "tornado"
        case .rest: return "bed.double.fill"
        default: return "building.2.fill"
        }
    }

    static func clearanceColor(_ c: Clearance) -> String {
        switch c {
        case .fits: return MapColors.green
        case .tight: return MapColors.orange
        case .tooLow: return MapColors.red
        case .unknown: return MapColors.gray
        }
    }

    public static func sturdy(_ p: PlaceItem, now: Date = Date(), you: MapYou = .shared) -> MapDetailCard {
        MapDetailCard(id: "sturdy:\(p.id)", title: p.title, subtitle: [p.what, p.t].compactMap { $0 }.joined(separator: " · "),
                      systemImage: coverSymbol(p.kind), color: MapColors.purple, rows: distanceRow(p.point, you: you) + hoursRows(p, now: now),
                      text: "A last choice in a tornado if you can't drive out of its way. It may be locked. Inside: lowest floor, a small room in the middle, away from windows.",
                      actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p.point))],
                      layerID: PlacesInfo.shelter)
    }

    public static func rest(_ p: PlaceItem, you: MapYou = .shared) -> MapDetailCard {
        MapDetailCard(id: "rest:\(p.id)", title: p.title, subtitle: p.what, systemImage: "bed.double.fill", color: MapColors.blue,
                      rows: distanceRow(p.point, you: you) + [Row("Open or closed", "Not known here. Check the state's 511.")],
                      actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p.point))],
                      layerID: PlacesInfo.pullOffs)
    }

    public static func pullOff(_ p: PullOff, you: MapYou = .shared) -> MapDetailCard {
        var rows = distanceRow(p.point, you: you)
        rows.append(Row("Kind", p.kind.title))
        if !p.photos.isEmpty { rows.append(Row("Photos", "\(p.photos.count)")) }
        return MapDetailCard(id: "pulloff:\(p.id)", title: p.title, subtitle: "Your pull-off spot", systemImage: "parkingsign", color: MapColors.blue,
                             rows: rows, text: p.note.isEmpty ? nil : p.note,
                             actions: [.init("Open", systemImage: "photo", .route(PlacesRoute.pullOff(p.id).route)),
                                       .init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(p.point))],
                             layerID: PlacesInfo.pullOffs)
    }

    public static func overpass(_ f: MapFeature) -> MapDetailCard {
        var c = RoadCards.bridge(f, layerID: PlacesInfo.overpasses)
        c.id = "check-" + c.id
        c.systemImage = "person.2.wave.2"
        c.color = MapColors.orange
        c.text = "People under it in a storm? Call 911 and say which road is over which road. Don't stop under it yourself: it blocks the road, and in a tornado the wind there is stronger."
        c.actions = [.init("Who to call", systemImage: "phone", .route(PlacesRoute.whoToCall.route)),
                     .init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(f.location ?? f.tap))]
        return c
    }

    public static func viewpoint(_ s: ViewSpot, toward: Int, you: MapYou = .shared) -> MapDetailCard {
        let look = toward >= 0 ? toward : (0..<8).map { $0 * 2 }.max { ViewSpot.toward($0, s.miles) < ViewSpot.toward($1, s.miles) } ?? 0
        let miles = ViewSpot.toward(look, s.miles)
        var rows = distanceRow(s.point, you: you)
        for k in 0..<8 {
            let m = ViewSpot.toward(k * 2, s.miles)
            rows.append(Row(Compass.name(for: Double(k) * 45).capitalized, m < 1 ? "Blocked" : "\(m)\(m >= 25 ? "+" : "") mi"))
        }
        rows.append(Row("Rise", "\(s.riseFeet) ft above the land around it"))
        rows.append(Row("Road surface", (RoadClass(rawValue: s.surface) ?? .unknown).title))
        let dir = Compass.name(for: Double(look) * 22.5)
        return MapDetailCard(id: "view:\(s.id)", title: miles < 1 ? "View blocked to the \(dir)" : "\(ViewSpot.grade(miles)) to the \(dir), \(miles) mi",
                             subtitle: s.road.isEmpty ? nil : s.road, systemImage: "binoculars.fill", color: viewColor(miles), rows: rows,
                             text: "Worked out from ground height and trees, not visited. Newer trees and buildings can block it.",
                             actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond", .directions(s.point)),
                                       .init("Save as a pull-off", systemImage: "parkingsign", .route(PlacesRoute.newPullOff(s.point, name: s.road.isEmpty ? "" : "View from \(s.road)").route))],
                             layerID: PlacesInfo.viewpoints)
    }

    static func viewColor(_ miles: Int) -> String {
        miles >= 15 ? "#2166AC" : miles >= 8 ? "#4DAC26" : miles >= 4 ? "#D4A600" : MapColors.gray
    }

    public static func hexagon(_ f: MapFeature, score s: ChaseScore) -> MapDetailCard {
        let hex = f.featureID.flatMap { Int($0) ?? Double($0).map { Int($0) } }
        var parts: [ChasePart: Double] = [:]
        for k in ChasePart.allCases where k != .signal { if let v = f.double(k.rawValue) { parts[k] = v } }
        if let hex, let v = s.signal[hex] { parts[.signal] = Double(v) }
        let total = s.score(parts: parts, hex: hex)
        func pct(_ key: String) -> Int { Int(f.double(key) ?? 0) }
        func detail(_ k: ChasePart) -> String? {
            switch k {
            case .roads: return f.double("dens").map { String(format: "%.1f mi of road per square mile", $0) }
            case .grid: return nil
            case .surface:
                guard f.double("pv") != nil else { return nil }
                var t = ["\(pct("pv"))% paved", "\(pct("gv"))% gravel"]
                if pct("dt") > 0 { t.append("\(pct("dt"))% dirt") }
                if pct("un") > 0 { t.append("\(pct("un"))% unknown") }
                return t.joined(separator: ", ")
            case .maintenance: return f.double("mn").map { "\(Int($0))% minimum maintenance or trail" }
            case .trees: return f.double("trp").map { "\(Int($0))% under trees" }
            case .terrain: return f.double("rel").map { "\(Int($0)) ft from low to high" }
            case .rivers:
                guard let name = f.string("rvn") else { return parts[.rivers] != nil ? "No big river close by" : nil }
                guard f.double("rvg") != nil else { return "\(name): distance between crossings isn't known" }
                return f.double("rva") == 1 ? "\(name): at least \(pct("rvg")) mi between crossings; the next one the other way isn't in the data"
                    : "\(name): about \(pct("rvg")) mi between crossings"
            case .signal: return parts[.signal] == nil ? nil : "Data worked in \(Int(parts[.signal] ?? 0))% of your checks"
            }
        }
        var rows: [Row] = []
        for k in ChasePart.allCases {
            let v = parts[k].map { "\(Int($0))" } ?? "No data"
            let off = (s.weights[k] ?? 0) == 0 ? " (not counted)" : ""
            rows.append(Row(k.title, [v + off, detail(k)].compactMap { $0 }.joined(separator: " · ")))
        }
        if let hex, s.driven.contains(hex) { rows.append(Row("You've driven here", "+\(ChaseScore.drivenBonus)")) }
        return MapDetailCard(id: "hex:\(hex.map(String.init) ?? "?")", title: total.map { "Chaseability \($0) of 100" } ?? "Chaseability unknown",
                             subtitle: total.map(ChaseScore.word), systemImage: "hexagon.fill", color: total.map(ChaseScore.color) ?? MapColors.gray, rows: rows,
                             text: "Each part goes from 0 (bad) to 100 (good). It doesn't know today's road conditions.", layerID: PlacesInfo.chaseability)
    }
}
