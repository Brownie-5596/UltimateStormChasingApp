import Foundation
import ChaseKit
import StormRadioCore
import MapCore
import LocalCore

/// Somewhere to get off the road.
public struct Refuge: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case shelter, restArea, town
        public var label: String {
            switch self {
            case .shelter: return "Open emergency shelter"
            case .restArea: return "Rest area"
            case .town: return "Town"
            }
        }
        public var symbol: String {
            switch self {
            case .shelter: return "house.fill"
            case .restArea: return "parkingsign"
            case .town: return "building.2.fill"
            }
        }
    }
    public var kind: Kind
    public var name: String
    public var point: GeoPoint
    /// Street address, truck spaces and so on.
    public var note: String?
    public var id: String { "\(kind.rawValue)-\(name)-\(Int(point.lat * 1000))-\(Int(point.lon * 1000))" }

    public init(kind: Kind, name: String, point: GeoPoint, note: String? = nil) {
        self.kind = kind
        self.name = name
        self.point = point
        self.note = note
    }
}

public enum RefugeFeeds {
    // MARK: Rest areas

    public static func restAreaRequest(_ s: HazardState) -> (url: URL, body: Data?)? {
        switch s {
        case .nd: return (NorthDakota.url("restareas"), nil)
        case .mn: return (URL(string: "https://api-511x-mn.carsprogram.org/rest-areas/map-features")!, nil)
        case .ne, .ia, .ks: return CastleRock.url(s).map { ($0, CastleRock.request(s, layers: CastleRock.restAreaLayers)) }
        case .sd: return nil
        }
    }

    public static func restAreas(_ data: Data, state: HazardState) throws -> [Refuge] {
        switch state {
        case .nd:
            return try J.features(data, "North Dakota's rest areas").compactMap { f in
                guard let p = f["properties"] as? [String: Any], let pt = J.geometry(f["geometry"]).point, let name = J.text(p["SITE_NAME"]) else { return nil }
                let trucks = J.num(p["TRUCK_SPACES"]).map { "\(Int($0)) truck spaces" }
                return Refuge(kind: .restArea, name: "\(name) rest area", point: pt, note: [J.text(p["SITE_LOCATION"]), trucks, J.text(p["REMARKS"])].compactMap { $0 }.joined(separator: ". "))
            }
        case .mn:
            return try J.features(data, "Minnesota's rest areas").compactMap { f in
                let p = f["properties"] as? [String: Any] ?? [:]
                guard let pt = J.geometry(f["geometry"]).point, let name = J.text(p["title"]) ?? J.text(p["name"]),
                      !RoadText.matches("closed", J.text(p["tooltip"]) ?? "") else { return nil }
                return Refuge(kind: .restArea, name: RoadText.matches("rest area|center", name) ? name : "\(name) rest area", point: pt)
            }
        case .ne, .ia, .ks:
            return try CastleRock.items(data, "\(state.name)'s rest areas").items.compactMap { m in
                guard m["__typename"] as? String == "RestArea", let name = J.text(m["title"]), !RoadText.matches("closed", J.text(m["tooltip"]) ?? ""),
                      let pt = ((m["features"] as? [[String: Any]]) ?? []).compactMap({ J.geometry($0["geometry"]).point }).first else { return nil }
                return Refuge(kind: .restArea, name: name, point: pt)
            }
        case .sd: return []
        }
    }

    // MARK: Emergency shelters (FEMA and the Red Cross)

    public static let sheltersURL = URL(string: "https://gis.fema.gov/arcgis/rest/services/NSS/OpenShelters/MapServer/0/query?where=state+IN+(%27ND%27,%27SD%27,%27MN%27,%27NE%27,%27IA%27,%27KS%27)&outFields=shelter_name,address,city,state,shelter_status&outSR=4326&f=geojson")!

    public static func shelters(_ data: Data) throws -> [Refuge] {
        try J.features(data, "FEMA's shelter list").compactMap { f in
            guard let p = f["properties"] as? [String: Any], let pt = J.geometry(f["geometry"]).point, let name = J.text(p["shelter_name"]),
                  !RoadText.matches("closed", J.text(p["shelter_status"]) ?? "") else { return nil }
            return Refuge(kind: .shelter, name: Spoken.placeCase(name), point: pt, note: [J.text(p["address"]), J.text(p["city"])].compactMap { $0 }.joined(separator: ", "))
        }
    }
}

/// Low visibility near you, and where to go.
public struct WhiteoutCall: Hashable, Sendable {
    public struct Choice: Hashable, Sendable, Identifiable {
        public var refuge: Refuge
        public var miles: Double
        public var bearing: Double
        /// A road reported closed, or a no travel area, seems to be in the way.
        public var pastClosure = false
        public var id: String { refuge.id }
    }
    public var station: RoadOb
    public var stationMiles: Double
    public var choices: [Choice]
}

public enum Whiteout {
    public static let stationMiles = 20.0

    /// Fresh stations reading low visibility. Fog counts too: you can't see either way. A road station's sensor gets
    /// blocked by snow or dirt, so one that disagrees with every airport within 15 miles (all 5 miles or better) is left out.
    public static func low(_ obs: [RoadOb], limit: Double, now: Date) -> [RoadOb] {
        let fresh = obs.filter { $0.isFresh(now) && $0.visibilityMiles != nil }
        return fresh.filter { o in
            guard o.visibilityMiles! <= limit else { return false }
            guard o.roadStation else { return true }
            let airports = fresh.filter { !$0.roadStation && abs($0.point.lat - o.point.lat) < 0.3 && Geo.distanceMiles($0.point, o.point) <= 15 }
            return airports.isEmpty || airports.contains { $0.visibilityMiles! < 5 }
        }
    }

    public static func station(near you: GeoPoint, obs: [RoadOb], limit: Double, now: Date) -> (ob: RoadOb, miles: Double)? {
        low(obs, limit: limit, now: now)
            .map { (ob: $0, miles: Geo.distanceMiles(you, $0.point)) }
            .filter { $0.miles <= stationMiles }.min { $0.miles < $1.miles }
    }

    /// The nearest places, always at least one town, with the ones past a known closure last. Straight-line miles: the
    /// real way there isn't checked.
    public static func choices(near you: GeoPoint, refuges: [Refuge], towns: [LocalTown], count: Int = 3, pastClosure: (GeoPoint) -> Bool = { _ in false }) -> [WhiteoutCall.Choice] {
        func choice(_ r: Refuge) -> WhiteoutCall.Choice {
            .init(refuge: r, miles: Geo.distanceMiles(you, r.point), bearing: Geo.bearing(from: you, to: r.point), pastClosure: pastClosure(r.point))
        }
        func better(_ a: WhiteoutCall.Choice, _ b: WhiteoutCall.Choice) -> Bool { a.pastClosure == b.pastClosure ? a.miles < b.miles : b.pastClosure }
        let t = towns.filter { abs($0.point.lat - you.lat) < 0.7 && abs($0.point.lon - you.lon) < 1 }
            .map { choice(Refuge(kind: .town, name: "\($0.name), \($0.state)", point: $0.point)) }.sorted(by: better)
        let other = refuges.map(choice).filter { $0.miles <= 40 }.sorted(by: better)
        var out = Array((t.prefix(count) + other.prefix(count)).sorted(by: better).prefix(count))
        if let first = t.first, !out.contains(where: { $0.refuge.kind == .town }) { out[out.count - 1] = first }
        return out.sorted(by: better)
    }

    public static func call(you: GeoPoint, obs: [RoadOb], refuges: [Refuge], towns: [LocalTown], limit: Double, now: Date, pastClosure: (GeoPoint) -> Bool = { _ in false }) -> WhiteoutCall? {
        guard let s = station(near: you, obs: obs, limit: limit, now: now) else { return nil }
        return WhiteoutCall(station: s.ob, stationMiles: s.miles, choices: choices(near: you, refuges: refuges, towns: towns, pastClosure: pastClosure))
    }

    static func visibility(_ v: Double) -> String {
        switch v {
        case ..<0.2: return "less than a quarter mile"
        case ..<0.375: return "a quarter mile"
        case ..<0.625: return "half a mile"
        case ..<0.875: return "three quarters of a mile"
        default: return Spoken.plural(Int(v.rounded()), "mile")
        }
    }

    static func shortVisibility(_ v: Double) -> String { v < 0.2 ? "under ¼ mi" : v < 0.375 ? "¼ mi" : v < 0.625 ? "½ mi" : v < 0.875 ? "¾ mi" : "\(Int(v.rounded())) mi" }

    public static func alert(_ c: WhiteoutCall, heading: Double, layerID: String) -> DrivingAlert {
        let v = c.station.visibilityMiles ?? 0
        var title = "Visibility \(shortVisibility(v)) \(c.stationMiles < 3 ? "here" : "\(Int(c.stationMiles.rounded())) mi away")"
        var spoken = "Low visibility. \(Spoken.capitalizeFirst(visibility(v))) at a station \(c.stationMiles < 3 ? "right by you" : "\(Spoken.distance(c.stationMiles)) away")."
        if let n = c.choices.first, n.pastClosure {
            title += " · places to stop are past a closure"
            spoken += " The places to stop near you all seem to be past a road reported closed."
        } else if let n = c.choices.first {
            let turn = RelativeDirection.phrase(bearing: n.bearing, heading: heading) ?? "to the \(Compass.name(for: n.bearing))"
            title += " · nearest: \(n.refuge.name), \(AheadOfMe.shortDistance(n.miles))"
            spoken += " The nearest place to stop is \(n.refuge.name.replacingOccurrences(of: ", [A-Z]{2}$", with: "", options: .regularExpression)), "
                + (n.miles < 1 ? "right here." : "\(Spoken.distance(n.miles)) \(turn). The way there isn't checked.")
        }
        // Below a closed road (3): that one has to be said first. Again only if it gets clearly worse, or when the 15 minutes are over.
        return DrivingAlert(id: "\(layerID).\(v < 0.375 ? "quarter" : "half")", title: title, spoken: spoken, miles: 0, systemImage: "eye.slash.fill",
                            color: "#FF2D55", priority: 2, layerID: layerID)
    }
}

// MARK: - Blowing snow (WPC Winter Storm Severity Index)

public struct DriftArea: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// Minor, Moderate, Major or Extreme.
    public var level: Int
    public var start: Date?
    public var end: Date?
    public var areas: [GeoPolygon]

    public static let names = ["", "Minor", "Moderate", "Major", "Extreme"]
    public static let colors = ["", "#FFE066", "#FF9500", "#FF3B30", "#AF52DE"]
    public var name: String { Self.names[level] }
    public var color: String { Self.colors[level] }
}

public enum BlowingSnowIndex {
    /// Layer 24 is blowing snow for the next 24 hours or so (day 1), layer 25 is day 2.
    public static func url(day: Int) -> URL {
        URL(string: "https://mapservices.weather.noaa.gov/vector/rest/services/outlooks/wpc_wssi/MapServer/\(23 + day)/query?where=impact+NOT+LIKE+%27WINTER%25%27"
            + "&outFields=impact,start_time,end_time&geometry=-104.1,36.9,-89.4,49.1&geometryType=esriGeometryEnvelope&inSR=4326&outSR=4326"
            + "&maxAllowableOffset=0.01&geometryPrecision=3&f=geojson")!
    }

    public static func parse(_ data: Data) throws -> [DriftArea] {
        try J.features(data, "The blowing snow forecast").enumerated().compactMap { i, f in
            let p = f["properties"] as? [String: Any] ?? [:]
            guard let level = DriftArea.names.firstIndex(where: { !$0.isEmpty && $0.uppercased() == J.text(p["impact"])?.uppercased() }) else { return nil }
            let g = J.geometry(f["geometry"])
            return g.areas.isEmpty ? nil : DriftArea(id: "\(i)", level: level, start: time(p["start_time"]), end: time(p["end_time"]), areas: g.areas)
        }
    }

    /// "18Z 2026/12/13"
    static func time(_ v: Any?) -> Date? {
        guard let s = J.text(v) else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "HH'Z' yyyy/MM/dd"
        return f.date(from: s)
    }
}

// MARK: - Cameras

public struct RoadCamera: Codable, Hashable, Sendable, Identifiable {
    public struct View: Codable, Hashable, Sendable, Identifiable {
        public var title: String
        public var url: URL
        public var id: String { url.absoluteString }
    }
    public var id: String
    public var state: HazardState
    public var name: String
    public var point: GeoPoint
    public var views: [View]
}

public enum CameraFeeds {
    public static func requests(_ s: HazardState) -> [(url: URL, body: Data?)] {
        switch s {
        case .nd: return [(NorthDakota.url("cameras"), nil)]
        case .sd: return [(SouthDakota.iconsURL("cameras"), nil), (SouthDakota.iconsURL("rwis"), nil)]
        case .mn: return [(URL(string: "https://api-511x-mn.carsprogram.org/cameras/map-features")!, nil)]
        case .ne, .ia, .ks: return CastleRock.url(s).map { [($0, CastleRock.request(s, layers: CastleRock.cameraLayers))] } ?? []
        }
    }

    /// Only https pictures: the app can't load others.
    static func link(_ v: Any?) -> URL? {
        guard let s = J.text(v), s.hasPrefix("https://") else { return nil }
        // Drop the "?1797989880000" the Nebraska and Kansas sites add; it only defeats caches.
        return URL(string: s.replacingOccurrences(of: "\\?\\d+$", with: "", options: .regularExpression))
    }

    public static func parse(_ data: Data, state: HazardState) throws -> [RoadCamera] {
        func camera(_ id: String, _ name: String, _ g: Any?, _ views: [RoadCamera.View]) -> RoadCamera? {
            guard !views.isEmpty, let p = J.geometry(g).point else { return nil }
            return RoadCamera(id: "\(state.rawValue.lowercased())-\(id)", state: state, name: name, point: p, views: views)
        }
        switch state {
        case .nd:
            return try J.features(data, "North Dakota's cameras").compactMap { f in
                let list = ((f["properties"] as? [String: Any])?["Cameras"] as? [[String: Any]]) ?? []
                let views = list.compactMap { c in link(c["FullPath"]).map { RoadCamera.View(title: J.text(c["Direction"]).map { "Looking \($0.lowercased())" } ?? "Picture", url: $0) } }
                let name = J.text(list.first?["Description"]).map { $0.replacingOccurrences(of: " - NDDOT", with: "").replacingOccurrences(of: " - (North|South|East|West|Pavement)\\b", with: "", options: .regularExpression) }
                return camera(J.text(f["id"]) ?? "", name ?? "Camera", f["geometry"], views)
            }
        case .sd:
            return try J.features(data, "South Dakota's cameras").compactMap { f in
                let p = f["properties"] as? [String: Any] ?? [:]
                let views = ((p["cameras"] as? [[String: Any]]) ?? []).compactMap { c in
                    link(c["image"]).map { RoadCamera.View(title: (J.text(c["name"]) ?? "Picture").replacingOccurrences(of: "Camera Looking", with: "Looking"), url: $0) }
                }
                return camera(J.text(f["id"]) ?? "", [J.text(p["name"]), J.text(p["route"]) ?? J.text(p["description"])].compactMap { $0 }.joined(separator: ", "), f["geometry"], views)
            }
        case .mn:
            return try J.features(data, "Minnesota's cameras").compactMap { f in
                let p = f["properties"] as? [String: Any] ?? [:]
                let views = ((p["views"] as? [[String: Any]]) ?? []).compactMap { v -> RoadCamera.View? in
                    // Video cameras also have a still picture.
                    (J.text(v["type"]) == "STILL_IMAGE" ? link(v["url"]) : link(v["videoPreviewUrl"])).map { .init(title: J.text(v["name"]) ?? "Picture", url: $0) }
                }
                return camera(J.text(p["id"]) ?? "", J.text(p["name"]) ?? "Camera", f["geometry"], views)
            }
        case .ne, .ia, .ks:
            return try CastleRock.items(data, "\(state.name)'s cameras").items.compactMap { m in
                guard m["__typename"] as? String == "Camera", (m["active"] as? Bool) != false else { return nil }
                let title = (J.text(m["title"]) ?? "Camera").replacingOccurrences(of: "Unknown: ", with: "")
                let views = ((m["views"] as? [[String: Any]]) ?? []).compactMap { v in
                    link(v["url"]).map { RoadCamera.View(title: (J.text(v["title"]) ?? title).replacingOccurrences(of: "Unknown: ", with: "").replacingOccurrences(of: title + ": ", with: ""), url: $0) }
                }
                return camera((J.text(m["uri"]) ?? "").replacingOccurrences(of: "camera/", with: ""), title,
                              ((m["features"] as? [[String: Any]]) ?? []).first?["geometry"], views)
            }
        }
    }
}

// MARK: - Stuck drivers from local reports

public enum StuckReports {
    /// Local reports (NWS, spotters, scanners, posts) of the last 6 hours that sound like someone is stranded.
    public static func from(_ reports: [LocalReport], now: Date) -> [LocalReport] {
        reports.filter { r in
            guard let p = r.place, p.point != nil, !(p.precision?.isRough ?? false), p.precision != .county else { return false }
            let age = now.timeIntervalSince(r.postedAt)
            return age >= -300 && age <= 6 * 3600 && RoadText.saysStuck(r.text)
        }.sorted { $0.postedAt > $1.postedAt }
    }
}
