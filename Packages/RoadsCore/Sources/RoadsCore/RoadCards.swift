import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// The "Fix this road" route a road card's button opens: `roads:fix?lat=…&lon=…&way=…&edge=…&cls=…&name=…&state=…`.
public struct RoadFixRequest: Hashable, Sendable {
    public var point: GeoPoint
    public var wayID: Int64?
    public var edgeID: Int?
    public var mapClass: RoadClass?
    public var name: String?
    public var state: String?
    /// Editing an existing correction.
    public var correctionID: String?

    public init(point: GeoPoint, wayID: Int64? = nil, edgeID: Int? = nil, mapClass: RoadClass? = nil, name: String? = nil,
                state: String? = nil, correctionID: String? = nil) {
        self.point = point
        self.wayID = wayID
        self.edgeID = edgeID
        self.mapClass = mapClass
        self.name = name
        self.state = state
        self.correctionID = correctionID
    }

    /// The part after "roads:".
    public var routeID: String {
        var c = URLComponents()
        c.path = "fix"
        var q = [URLQueryItem(name: "lat", value: String(format: "%.6f", point.lat)),
                 URLQueryItem(name: "lon", value: String(format: "%.6f", point.lon))]
        if let wayID { q.append(URLQueryItem(name: "way", value: String(wayID))) }
        if let edgeID { q.append(URLQueryItem(name: "edge", value: String(edgeID))) }
        if let mapClass { q.append(URLQueryItem(name: "cls", value: mapClass.rawValue)) }
        if let name, !name.isEmpty { q.append(URLQueryItem(name: "name", value: name)) }
        if let state { q.append(URLQueryItem(name: "state", value: state)) }
        if let correctionID { q.append(URLQueryItem(name: "id", value: correctionID)) }
        c.queryItems = q
        return c.string ?? "fix"
    }

    public var route: String { "\(RoadsInfo.moduleID):\(routeID)" }

    public init?(routeID: String) {
        guard let c = URLComponents(string: routeID), c.path == "fix" else { return nil }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard let lat = q["lat"].flatMap(Double.init), let lon = q["lon"].flatMap(Double.init) else { return nil }
        point = GeoPoint(lat: lat, lon: lon)
        wayID = q["way"].flatMap { Int64($0) }
        edgeID = q["edge"].flatMap { Int($0) }
        mapClass = q["cls"].flatMap(RoadClass.init(rawValue:))
        name = q["name"]
        state = q["state"]
        correctionID = q["id"]
    }
}

/// Cards for tapped road features (properties written by data/pipelines/roads/pipeline.py).
public enum RoadCards {
    static let highwayWords: [String: String] = [
        "motorway": "Interstate / freeway", "trunk": "Major highway", "primary": "U S or state highway",
        "secondary": "State highway", "tertiary": "County road (major)", "unclassified": "Rural road",
        "residential": "Local road", "living_street": "Local street", "road": "Road", "track": "Field road / track",
        "motorway_link": "Ramp", "trunk_link": "Ramp", "primary_link": "Ramp", "secondary_link": "Ramp", "tertiary_link": "Ramp",
    ]

    static let confidenceWords = ["high": "High", "medium": "Medium", "low": "Low"]

    /// The state of a per-file style layer ("roads.surface.line.nd" → "ND").
    public static func state(ofStyleLayer id: String) -> String? {
        guard let last = id.split(separator: ".").last, last.count == 2 else { return nil }
        return last.uppercased()
    }

    public static func road(_ f: MapFeature, layerID: String, overrides: [(edge: Int, way: Int64, cls: RoadClass)] = []) -> MapDetailCard {
        let cls = RoadClass(rawValue: f.string("c") ?? "") ?? .unknown
        let name = [f.string("nm"), f.string("ref")].compactMap { $0 }.filter { !$0.isEmpty }
        let title = name.isEmpty ? (highwayWords[f.string("hw") ?? ""] ?? "Road") : name.joined(separator: " · ")
        let edge = f.featureID.flatMap { Int($0) }
        let way = f.string("osm").flatMap { Int64($0) }
        let fixed = overrides.first { $0.edge == edge && $0.way == way }?.cls
        var rows: [MapDetailCard.Row] = []
        if let fixed {
            rows.append(.init("Surface", "\(fixed.title) (your fix; the data says \(cls.title.lowercased()))"))
        } else {
            rows.append(.init("Surface", cls.title))
        }
        rows.append(.init("Confidence", confidenceWords[f.string("conf") ?? ""] ?? "Unknown"))
        if let src = f.string("src") { rows.append(.init("Source", src)) }
        if let why = f.string("why"), !why.isEmpty { rows.append(.init("Detail", why)) }
        let st = state(ofStyleLayer: f.styleLayerID)
        rows.append(.init("Speed limit", SpeedDefaults.text(posted: f.double("spd").map { Int($0) }, postedSource: f.string("spds"),
                                                            stateDefault: f.double("spdd").map { Int($0) }, law: f.string("spdl"))))
        if let hw = f.string("hw") { rows.append(.init("Road type", highwayWords[hw] ?? hw)) }
        if f.bool("dead") == true || f.double("dead") == 1 { rows.append(.init("Dead end", "This road is a dead-end branch")) }
        if f.double("seas") == 1 { rows.append(.init("Seasonal", "May not be maintained in winter")) }
        if let acc = f.string("acc") { rows.append(.init("Access", acc.capitalized)) }
        if f.double("br") == 1 { rows.append(.init("Bridge", "Yes")) }
        if f.double("wet") == 1 { rows.append(.init("Warning", "Impassable when wet")) }
        if f.double("closed") == 1 { rows.append(.init("Warning", "Closed")) }
        let fix = RoadFixRequest(point: f.tap, wayID: way, edgeID: edge, mapClass: cls, name: name.first, state: st)
        let spoken = "\(name.first.map(RoadsWording.spokenName) ?? "This road") is \((fixed ?? cls).spoken)."
        return MapDetailCard(id: "road:\(f.featureID ?? f.string("osm") ?? "?")", title: title, subtitle: (fixed ?? cls).title,
                             systemImage: "road.lanes", color: (fixed ?? cls).color, rows: rows,
                             actions: [.init("Fix this road", systemImage: "pencil", .route(fix.route)),
                                       .init("Read aloud", systemImage: "speaker.wave.2", .speak(spoken))],
                             layerID: layerID)
    }

    public static func change(_ f: MapFeature, layerID: String) -> MapDetailCard {
        let from = RoadClass(rawValue: f.string("from") ?? "") ?? .unknown
        let to = RoadClass(rawValue: f.string("to") ?? "") ?? .unknown
        return MapDetailCard(id: "change:\(f.tap.lat),\(f.tap.lon)", title: f.string("label") ?? "Surface changes",
                             subtitle: "\(from.title) → \(to.title)", systemImage: "road.lanes", color: to.color,
                             rows: [.init("Before", from.title), .init("After", to.title)], layerID: layerID)
    }

    public static func junction(_ f: MapFeature, layerID: String) -> MapDetailCard {
        let kind = f.string("kind") ?? ""
        let posted = f.double("posted") == 1
        let (title, icon, color) = junctionLook(kind)
        var rows: [MapDetailCard.Row] = [.init("What", f.string("detail") ?? title)]
        rows.append(.init("Known how", posted ? "Mapped stop or yield sign (OpenStreetMap)"
                                              : "Assumed from road classes: the smaller road usually stops. Not checked on the ground."))
        return MapDetailCard(id: "junction:\(f.tap.lat),\(f.tap.lon)", title: title, systemImage: icon, color: color,
                             rows: rows, layerID: layerID)
    }

    public static func junctionLook(_ kind: String) -> (String, String, String) {
        switch kind {
        case "stop": return ("Stop sign", "octagon.fill", "#FF3B30")
        case "all_way_stop": return ("All-way stop", "octagon.fill", "#FF3B30")
        case "yield": return ("Yield sign", "triangle.fill", "#FF9500")
        case "stop_assumed": return ("Probable stop sign", "octagon", "#FF9500")
        case "t_end": return ("T intersection", "t.square.fill", "#FF9500")
        default: return ("Uncontrolled intersection", "exclamationmark.triangle.fill", "#FFCC00")
        }
    }

    public static func deadEnd(_ f: MapFeature, layerID: String) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = []
        if let len = f.double("len_mi") { rows.append(.init("Dead-end branch", String(format: "%.1f mi long", len))) }
        return MapDetailCard(id: "deadend:\(f.tap.lat),\(f.tap.lon)", title: "Dead end", subtitle: f.string("name"),
                             systemImage: "arrow.uturn.backward", color: "#FF9500", rows: rows, layerID: layerID)
    }

    public static func gate(_ f: MapFeature, layerID: String) -> MapDetailCard {
        MapDetailCard(id: "gate:\(f.tap.lat),\(f.tap.lon)", title: "Gate", subtitle: f.string("what")?.capitalized,
                      systemImage: "lock.fill", color: "#FF9500",
                      rows: [.init("Note", "Mapped in OpenStreetMap; may be open or locked.")], layerID: layerID)
    }

    public static func crossing(_ f: MapFeature, layerID: String, busyTrains: Int) -> MapDetailCard {
        let trains = Int(f.double("thru") ?? 0) + Int(f.double("switching") ?? 0)
        var rows: [MapDetailCard.Row] = [.init("Warning devices", (f.string("warn_text") ?? "unknown").capitalized)]
        if let road = f.string("road"), !road.isEmpty { rows.append(.init("Road", road)) }
        if let rr = f.string("rr"), !rr.isEmpty { rows.append(.init("Railroad", rr)) }
        rows.append(.init("Trains a day", trains > 0 ? "\(trains)" : "Few or not reported"))
        if let spd = f.double("maxspd"), spd > 0 { rows.append(.init("Train speed limit", "\(Int(spd)) mph")) }
        if let t = f.double("tracks"), t > 0 { rows.append(.init("Tracks", "\(Int(t))")) }
        if trains >= busyTrains { rows.append(.init("Busy line", "Long freight trains may block this road")) }
        if let id = f.string("id") { rows.append(.init("Crossing number", id)) }
        var actions: [MapDetailCard.Action] = []
        if let ens = f.string("ens")?.filter(\.isNumber), ens.count >= 10, let url = URL(string: "tel:\(ens)") {
            rows.append(.init("Railroad emergency line", ens))
            actions.append(.init("Call the railroad (stuck vehicle, gate problem)", systemImage: "phone.fill", .openURL(url)))
        }
        return MapDetailCard(id: "crossing:\(f.string("id") ?? "\(f.tap.lat)")", title: "Railroad crossing",
                             subtitle: f.string("road"), systemImage: "tram.fill",
                             color: (f.double("warn") ?? 0) >= 2 ? "#FF3B30" : "#FFCC00", rows: rows, actions: actions,
                             layerID: layerID)
    }

    public static func railLine(_ f: MapFeature, layerID: String) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = []
        if let o = f.string("owner"), !o.isEmpty { rows.append(.init("Railroad", o)) }
        if let s = f.string("subdiv"), !s.isEmpty { rows.append(.init("Subdivision", s)) }
        if let n = f.string("net") { rows.append(.init("Kind", n.capitalized)) }
        if let t = f.double("tracks"), t > 0 { rows.append(.init("Tracks", "\(Int(t))")) }
        if f.double("passenger") == 1 { rows.append(.init("Passenger trains", "Yes")) }
        return MapDetailCard(id: "rail:\(f.featureID ?? "\(f.tap.lat)")", title: "Railroad", subtitle: f.string("owner"),
                             systemImage: "tram", color: "#8E8E93", rows: rows, layerID: layerID)
    }

    public static func bridge(_ f: MapFeature, layerID: String) -> MapDetailCard {
        let kind = f.string("kind") ?? "other"
        let title: String
        switch kind {
        case "overpass": title = "Overpass"
        case "over railroad": title = "Bridge over a railroad"
        case "water": title = f.double("culvert") == 1 ? "Culvert" : "River or creek bridge"
        default: title = "Bridge"
        }
        var rows: [MapDetailCard.Row] = []
        if let c = f.string("carries"), !c.isEmpty { rows.append(.init("Carries", c)) }
        if let c = f.string("crosses"), !c.isEmpty { rows.append(.init("Crosses", c)) }
        if let u = f.double("clr_under_ft") { rows.append(.init("Clearance underneath", feetText(u))) }
        if let o = f.double("clr_on_ft") { rows.append(.init("Clearance on the bridge", feetText(o))) }
        if let y = f.double("year") {
            var t = "\(Int(y))"
            if let r = f.double("rebuilt") { t += ", rebuilt \(Int(r))" }
            rows.append(.init("Built", t))
        }
        if let s = f.string("status") { rows.append(.init("Status", s.capitalized)) }
        if let l = f.double("len_ft") { rows.append(.init("Length", "\(Int(l)) ft")) }
        if let c = f.string("cond") { rows.append(.init("Condition", c.capitalized)) }
        if f.double("scour") == 1 { rows.append(.init("Flooding", "Scour critical: can be undermined by high water")) }
        if let id = f.string("id") { rows.append(.init("Bridge number", id)) }
        return MapDetailCard(id: "bridge:\(f.string("id") ?? "\(f.tap.lat)")", title: title, subtitle: f.string("carries"),
                             systemImage: kind == "water" ? "water.waves" : "road.lanes", color: kind == "water" ? "#32ADE6" : "#8E8E93",
                             rows: rows, layerID: layerID)
    }

    public static func feetText(_ feet: Double) -> String {
        let whole = Int(feet)
        let inches = Int(((feet - Double(whole)) * 12).rounded())
        return inches == 0 ? "\(whole) ft" : (inches == 12 ? "\(whole + 1) ft" : "\(whole) ft \(inches) in")
    }

    public static func river(_ f: MapFeature, layerID: String) -> MapDetailCard {
        let name = f.string("name") ?? "River"
        var rows: [MapDetailCard.Row] = []
        func side(_ label: String, _ road: String?, _ mi: Double?, _ dir: String?) {
            if let road, let mi {
                rows.append(.init(label, "\(road) · \(String(format: "%.1f", mi)) mi \(dir ?? "")"))
            } else {
                rows.append(.init(label, "None in this state's file"))
            }
        }
        side("Next crossing upstream", f.string("up"), f.double("up_mi"), f.string("up_dir"))
        side("Next crossing downstream", f.string("down"), f.double("down_mi"), f.string("down_dir"))
        if let n = f.double("crossings") { rows.append(.init("Crossings in this state", "\(Int(n))")) }
        var spoken = "\(name)."
        if let road = f.string("up"), let mi = f.double("up_mi") {
            spoken += " Upstream crossing: \(RoadsWording.spokenName(road)), \(String(format: "%.0f", mi)) miles."
        }
        if let road = f.string("down"), let mi = f.double("down_mi") {
            spoken += " Downstream crossing: \(RoadsWording.spokenName(road)), \(String(format: "%.0f", mi)) miles."
        }
        return MapDetailCard(id: "river:\(name):\(f.tap.lat)", title: name, subtitle: "Big river: few places to cross",
                             systemImage: "water.waves", color: "#32ADE6", rows: rows,
                             actions: [.init("Read aloud", systemImage: "speaker.wave.2", .speak(spoken))], layerID: layerID)
    }

    public static func riverCrossing(_ f: MapFeature, layerID: String) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = [.init("River", f.string("river") ?? "?")]
        if let up = f.double("gap_up_mi") { rows.append(.init("Next crossing upstream", String(format: "%.1f mi along the river", up))) }
        if let down = f.double("gap_down_mi") { rows.append(.init("Next crossing downstream", String(format: "%.1f mi along the river", down))) }
        rows.append(.init("Kind", f.double("bridge") == 1 ? "Bridge" : "Ford or low-water crossing"))
        return MapDetailCard(id: "rivercross:\(f.tap.lat),\(f.tap.lon)", title: f.string("road") ?? "River crossing",
                             subtitle: "Crosses the \(f.string("river") ?? "river")", systemImage: "road.lanes", color: "#32ADE6",
                             rows: rows, actions: [.init("Directions", systemImage: "arrow.triangle.turn.up.right.diamond",
                                                         .directions(f.location ?? f.tap))], layerID: layerID)
    }
}
