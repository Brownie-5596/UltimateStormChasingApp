import Foundation
import StormRadioCore
import MapCore

/// Is it the season when the winter road reports must have something in them?
enum Season {
    static func winterReports(_ d: Date) -> Bool {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        let m = c.component(.month, from: d), day = c.component(.day, from: d)
        return m >= 11 || m <= 3 || (m == 10 && day >= 20) || (m == 4 && day <= 10)
    }
}

// MARK: - North Dakota (NDDOT travel map files)

public enum NorthDakota {
    static let zone = "America/Chicago"
    public static func url(_ name: String) -> URL { URL(string: "https://travelfiles.dot.nd.gov/geojson/\(name)/\(name).json")! }

    /// `roads.json`: every state highway segment with its condition.
    public static func roads(_ data: Data) throws -> [RoadReport] {
        let feats = try J.features(data, "North Dakota's road report")
        guard !feats.isEmpty else { throw HazardFeedError.empty("North Dakota's road report") }
        let out = feats.compactMap { f -> RoadReport? in
            guard let p = f["properties"] as? [String: Any], let route = J.text(p["HwyDesc"]) else { return nil }
            let words = [J.text(p["CondQual"]), J.text(p["CondDesc"]), J.text(p["CondExtent"])].compactMap { $0 }
            let second = [J.text(p["CondSecQual"]), J.text(p["CondSecDesc"])].compactMap { $0 }
            let scattered = J.text(p["CondQual"])?.lowercased() == "scattered"
            // The travel map's own color key, and the words; the worse of the two wins.
            let byColor: RoadCondition
            switch J.text(p["ConditionCategory"]) {
            case "Green": byColor = .normal
            case "Blue": byColor = .wet
            case "Purple": byColor = scattered ? .partlyCovered : .covered
            case "Yellow", "LtBlue": byColor = .ice
            case "RedWhite": byColor = .noTravel
            case "Red": byColor = .closed
            default: byColor = .unknown
            }
            let text = (words + second).joined(separator: " ")
            var byWords = RoadText.condition(text)
            if byWords == .covered && scattered { byWords = .partlyCovered }
            let cond = max(byColor, byWords)
            let visi = [J.text(p["VisiQual"]), J.text(p["VisiDesc"])].compactMap { $0 }.joined(separator: " ")
            let density = J.text(p["VisiDensityDesc"]).flatMap { $0 == "Not Impacting Traffic" ? nil : $0 }
            let label = cond == .closed ? "Closed" : cond == .noTravel ? "No travel advised" : text.isEmpty ? cond.label : text
            var detail: [String] = []
            if cond >= .noTravel, !text.isEmpty { detail.append(text) }
            if !visi.isEmpty || density != nil { detail.append("Visibility: " + [visi, density ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")) }
            if let pr = J.text(p["PrecipDesc"]) { detail.append("Precipitation: " + [J.text(p["PrecipQual"]), pr].compactMap { $0 }.joined(separator: " ")) }
            if let s = J.text(p["TravelSpeeds"]), s != "Normal" { detail.append("Travel speeds: \(s.lowercased())") }
            if let c = J.text(p["Comment"]) { detail.append(c) }
            let g = J.geometry(f["geometry"])
            guard !g.lines.isEmpty else { return nil }
            // Divided highways have a line for each direction; everything else has one line for both.
            let one = (p["BidirectionalPair"] as? Bool) ?? false
            return RoadReport(id: "nd-road-\(J.text(f["id"]) ?? J.text(p["ObjectID"]) ?? route)", state: .nd,
                              kind: cond == .closed ? .closed : cond == .noTravel ? .noTravel : .condition, condition: cond,
                              ice: byColor == .ice || RoadText.saysIce(text), lowVisibility: density != nil || RoadText.saysLowVisibility(visi),
                              route: route, direction: one ? compass(J.text(p["Direction"])) : nil, title: "\(route): \(label)",
                              place: J.text(p["SegmentName"]), detail: detail.isEmpty ? nil : detail.joined(separator: ". "),
                              updated: J.local(p["EditTime"], zone: zone), lines: g.lines.map { LineTools.simplify($0) })
        }
        guard out.count * 2 > feats.count else { throw HazardFeedError.notTheFeed("North Dakota's road report") }
        return out
    }

    /// `alerts.json`: crashes, closures and warnings at a spot.
    /// `roads` (the same state's road list) tells where the highway is divided: only there does an alert's direction
    /// mean one side. Everywhere else it is just the way the state's mileposts run.
    public static func alerts(_ data: Data, now: Date, roads: [RoadReport] = []) throws -> [RoadReport] {
        let divided = roads.filter { $0.direction != nil }
        func side(_ d: Double?, _ route: String, _ text: String, _ at: GeoPoint?) -> Double? {
            guard let d, let at, let key = RoadText.routeKey(route, state: .nd), !RoadText.matches("both directions|all lanes|both lanes", text) else { return nil }
            return divided.contains { $0.direction == d && $0.routeKey == key && LineTools.distance(from: at, to: $0.lines) <= 0.15 } ? d : nil
        }
        return try J.features(data, "North Dakota's alerts").compactMap { f in
            guard let p = f["properties"] as? [String: Any], let route = J.text(p["HwyDesc"]) else { return nil }
            let icon = J.text(p["MapIconID"]) ?? "", desc = J.text(p["ConditionDesc"]) ?? "Alert"
            let comment = J.text(p["Comment"])
            let text = "\(desc). \(comment ?? "")"
            let kind: RoadReportKind
            if icon == "closed-blocked" || RoadText.saysClosed(text) { kind = .closed }
            else if RoadText.saysNoTravel(text) { kind = .noTravel }
            else if RoadText.saysCrash(text) { kind = RoadText.saysStuck(text) ? .stuck : .crash }
            else if RoadText.saysStuck(text) { kind = .stuck }
            else if icon == "width-height" || icon.hasPrefix("informational") || RoadText.isRoutine(text) { return nil }
            else { kind = .incident }
            // Finished ones stay in the file for months. Closures are kept until the state takes them out.
            if kind != .closed, kind != .noTravel, let end = J.local(p["EffectiveUntil"], zone: zone), end < now.addingTimeInterval(-3600) { return nil }
            let g = J.geometry(f["geometry"])
            let first = kind == .closed ? "Closed" : kind == .noTravel ? "No travel advised" : (desc == "Warning" ? "Caution" : desc)
            return RoadReport(id: "nd-alert-\(J.text(f["id"]) ?? route)", state: .nd, kind: kind,
                              condition: kind == .closed ? .closed : kind == .noTravel ? .noTravel : .unknown, ice: RoadText.saysIce(text),
                              route: route, direction: side(compass(J.text(p["Direction"])), route, text, g.point ?? g.lines.first?.first), title: "\(route): \(first)",
                              place: J.text(p["PublicFrom"]).flatMap { $0.hasPrefix("No landmarks") ? nil : "Near \($0)" },
                              detail: comment == desc ? nil : comment, updated: J.local(p["ModifyTime"], zone: zone),
                              starts: J.local(p["EventStartDateTime"], zone: zone), lines: g.lines, point: g.point)
        }
    }

    /// Where the alerts say a rest area is closed (the rest area list itself doesn't say).
    public static func closedRestAreas(_ data: Data, now: Date) throws -> [GeoPoint] {
        try J.features(data, "North Dakota's alerts").compactMap { f in
            guard let p = f["properties"] as? [String: Any], RoadText.matches("\\brest area\\b.*\\bclosed\\b|\\bclosed\\b.*\\brest area\\b", J.text(p["Comment"]) ?? "") else { return nil }
            if let end = J.local(p["EffectiveUntil"], zone: zone), end < now.addingTimeInterval(-3600) { return nil }
            let g = J.geometry(f["geometry"])
            return g.point ?? g.lines.first?.first
        }
    }

    /// `travelalerts.json`: "no travel advised" and travel alert areas. It was empty when this was written (Dec 23,
    /// 2026), so the field names come from the state map's own code.
    public static func travelAlerts(_ data: Data) throws -> [RoadReport] {
        try J.features(data, "North Dakota's travel alerts").compactMap { f in
            let p = f["properties"] as? [String: Any] ?? [:]
            let g = J.geometry(f["geometry"])
            // One that can't be drawn is reported by `undrawn`.
            guard !g.areas.isEmpty || !g.lines.isEmpty || g.point != nil else { return nil }
            let type = J.text(p["TypeDesc"]) ?? "Travel alert"
            let no = J.text(p["AlertTypeID"])?.lowercased() == "nta" || RoadText.saysNoTravel(type)
            let detail = [J.text(p["WeatherCond"]).map { "Weather: \($0)" }, J.text(p["RoadCond"]).map { "Roads: \($0)" }].compactMap { $0 }
            return RoadReport(id: "nd-area-\(J.text(f["id"]) ?? J.text(p["Description"]) ?? type)", state: .nd, kind: no ? .noTravel : .incident,
                              condition: no ? .noTravel : .unknown, title: no ? "No travel advised" : type, place: J.text(p["Description"]),
                              detail: detail.isEmpty ? nil : detail.joined(separator: ". "), updated: J.local(p["ModifyTime"], zone: zone),
                              lines: g.lines, areas: g.areas, point: g.areas.isEmpty && g.lines.isEmpty ? g.point : nil)
        }
    }

    /// Travel alerts without a usable place, in words.
    static func undrawn(_ data: Data) throws -> [String] {
        try J.features(data, "North Dakota's travel alerts").compactMap { f in
            let g = J.geometry(f["geometry"]), p = f["properties"] as? [String: Any] ?? [:]
            guard g.areas.isEmpty, g.lines.isEmpty, g.point == nil else { return nil }
            return [J.text(p["TypeDesc"]) ?? "Travel alert", J.text(p["Description"])].compactMap { $0 }.joined(separator: ": ")
        }
    }

    static func compass(_ s: String?) -> Double? {
        switch s?.uppercased() {
        case "N": return 0
        case "E": return 90
        case "S": return 180
        case "W": return 270
        default: return nil
        }
    }
}

// MARK: - South Dakota (SD511 files)

public enum SouthDakota {
    static let base = "https://sd.cdn.iteris-atis.com/"
    /// The road pieces. Their shapes hardly ever change.
    public static let segmentsURL = URL(string: base + "geojson/icons/metadata/road_condition_segments.geojson")!
    public static let conditionsURL = URL(string: base + "sd3/road_conditions.json")!
    /// Lines of construction and closures.
    public static let eventLinesURL = URL(string: base + "geojson/icons/metadata/event_condition_lines.geojson")!
    public static func iconsURL(_ kind: String) -> URL { URL(string: base + "geojson/icons/metadata/icons.\(kind).geojson")! }
    public static let eventKinds = ["incidents-accidents", "obstructions", "disasters", "road-work"]

    /// Counties and reservations with "no travel advised" or closed roads.
    public static let areasURL = URL(string: base + "geojson/icons/metadata/active_jurisdictions.geojson")!

    /// The county and reservation list. It was empty when this was written (Dec 23, 2026), so the exact words aren't
    /// known: whatever has no county shape or no clear meaning comes back in `undrawn`, to be shown as text.
    public static func areas(_ data: Data, counties: () -> [CountyShape] = { CountyIndex.shared.counties }) throws -> (reports: [RoadReport], undrawn: [String]) {
        let feats = try J.features(data, "South Dakota's county travel list")
        guard !feats.isEmpty else { return ([], []) }
        let shapes = counties().filter { $0.state == "SD" }
        var out: [RoadReport] = [], undrawn: [String] = []
        for f in feats {
            let p = f["properties"] as? [String: Any] ?? [:]
            let name = J.text(p["jurisdiction"]) ?? "Unnamed area"
            let words = (J.text(p["restriction"]) ?? "Travel restriction").replacingOccurrences(of: "_", with: " ")
            let closed = RoadText.saysClosed(words), no = RoadText.saysNoTravel(words)
            var areas = J.geometry(f["geometry"]).areas
            if areas.isEmpty {
                let plain = name.replacingOccurrences(of: ",? (SD|South Dakota)$", with: "", options: [.regularExpression, .caseInsensitive])
                areas = shapes.first { $0.name.caseInsensitiveCompare(plain) == .orderedSame }?.shape.polygons ?? []
            }
            guard closed || no, !areas.isEmpty else {
                undrawn.append("\(closed ? "Roads closed" : no ? "No travel advised" : Spoken.capitalizeFirst(words.lowercased())): \(name)")
                continue
            }
            out.append(RoadReport(id: "sd-area-\(name)-\(closed ? "closed" : "notravel")", state: .sd, kind: closed ? .closed : .noTravel, condition: closed ? .closed : .noTravel,
                                  title: "\(name): \(closed ? "Roads closed" : "No travel advised")", place: name, areas: areas))
        }
        return (out, undrawn)
    }

    public static func conditions(segments: Data, conditions: Data, updated: Date?) throws -> [RoadReport] {
        let feats = try J.features(segments, "South Dakota's road list")
        let table = try J.object(conditions, "South Dakota's road conditions")
        guard !feats.isEmpty, !table.isEmpty else { throw HazardFeedError.empty("South Dakota's road conditions") }
        var known = 0
        let out = feats.compactMap { f -> RoadReport? in
            guard let id = J.text(f["id"]), let p = f["properties"] as? [String: Any] else { return nil }
            let codes = ((table[id] as? [String: Any])?["road_condition"] as? String ?? "unknown").split(separator: ",").map(String.init)
            if codes != ["unknown"] { known += 1 }
            let cond = codes.map(condition).max() ?? .unknown
            let route = J.text(p["route"])
            let g = J.geometry(f["geometry"])
            guard !g.lines.isEmpty else { return nil }
            let words = codes.map(words).joined(separator: ", ")
            return RoadReport(id: "sd-road-\(id)", state: .sd, kind: cond == .closed ? .closed : cond == .noTravel ? .noTravel : .condition,
                              condition: cond, ice: codes.contains(where: isIce), lowVisibility: codes.contains("reduced_vis"), route: route,
                              title: "\(route ?? "Road"): \(Spoken.capitalizeFirst(words))", place: J.text(p["description"]), updated: updated,
                              lines: g.lines.map { LineTools.simplify($0) })
        }
        guard known > 0 else { throw HazardFeedError.notTheFeed("South Dakota's road conditions") }
        return out
    }

    static func isIce(_ code: String) -> Bool { ["frost", "ice", "slippery"].contains { code.hasSuffix($0) } }

    /// The codes from SD511's own color key.
    static func condition(_ code: String) -> RoadCondition {
        if ["road_blocked", "impassable", "road_closed"].contains(where: { code.hasPrefix($0) }) { return .closed }
        if code == "no_travel" { return .noTravel }
        if isIce(code) || code.hasSuffix("hail") { return .ice }
        let scattered = code.hasPrefix("scattered_")
        switch scattered ? String(code.dropFirst(10)) : code {
        case "dry", "normal_seasonal": return .normal
        case "wet": return .wet
        case "slush": return .partlyCovered
        case "snow_cover", "drifting_snow", "snow_drifts", "packed_snow", "wet_snow": return scattered ? .partlyCovered : .covered
        // A code that isn't in the key (yet) counts by its words.
        default: return RoadText.condition(code)
        }
    }

    static func words(_ code: String) -> String {
        switch code {
        case "normal_seasonal": return "normal"
        case "reduced_vis": return "reduced visibility"
        case "no_travel": return "no travel advised"
        case "unknown": return "not reported"
        default: return code.replacingOccurrences(of: "_event", with: "").replacingOccurrences(of: "_construction", with: "").replacingOccurrences(of: "_", with: " ")
        }
    }

    /// Closures, crashes and other events. `details` are the icon files (name → data); the lines file says which are closures.
    public static func events(lines: Data, details: [Data]) throws -> [RoadReport] {
        var closedLines: [String: [[GeoPoint]]] = [:]
        for f in try J.features(lines, "South Dakota's closures") where (f["closure"] as? Bool) == true || J.text(f["condition"]) == "closure" {
            guard let id = J.text(f["event_id"]) else { continue }
            for l in J.geometry(f["geometry"]).lines.map({ LineTools.simplify($0) }) where !(closedLines[id] ?? []).contains(l) {
                closedLines[id, default: []].append(l)
            }
        }
        var out: [RoadReport] = []
        var described = Set<String>()
        for data in details {
            for f in try J.features(data, "South Dakota's events") {
                guard let p = f["properties"] as? [String: Any], let id = J.text(p["event_id"]) ?? J.text(f["id"]), !described.contains(id) else { continue }
                let head = J.text(p["headline"]) ?? "", text = RoadText.plain(J.text(p["report"]) ?? "")
                let kind: RoadReportKind
                if closedLines[id] != nil || RoadText.saysClosed(head) { kind = .closed }
                else if RoadText.saysNoTravel(head + ". " + text) { kind = .noTravel }
                else if RoadText.saysStuck(head + ". " + text) { kind = .stuck }
                else if RoadText.saysCrash(head) { kind = .crash }
                else if RoadText.isRoutine(head) { continue }
                else { kind = .incident }
                described.insert(id)
                let route = J.text(p["route"])
                let label = head.components(separatedBy: ": ").last ?? head
                let dir = J.text(p["dir"]) ?? ""
                let words = kind == .closed ? "Closed" : label == label.uppercased() ? Spoken.capitalizeFirst(label.lowercased()) : Spoken.capitalizeFirst(label)
                out.append(RoadReport(id: "sd-event-\(id)", state: .sd, kind: kind,
                                      condition: kind == .closed ? .closed : kind == .noTravel ? .noTravel : .unknown, ice: RoadText.saysIce(text),
                                      route: route, direction: RoadText.direction(dir), title: "\(route ?? "Road"): \(words)",
                                      place: J.text(p["location_description"]), detail: text.isEmpty ? nil : text,
                                      starts: J.seconds(p["start_time"]), lines: closedLines[id] ?? [], point: J.geometry(f["geometry"]).point))
            }
        }
        // A closure line with no description is still a closure.
        for (id, l) in closedLines where !described.contains(id) {
            out.append(RoadReport(id: "sd-event-\(id)", state: .sd, kind: .closed, condition: .closed, title: "Road closed", lines: l))
        }
        return out
    }
}

// MARK: - Nebraska, Iowa, Kansas (511 sites on the Castle Rock platform)

public enum CastleRock {
    public static func url(_ s: HazardState) -> URL? {
        switch s {
        case .ne: return URL(string: "https://511.nebraska.gov/api/graphql")
        case .ia: return URL(string: "https://511ia.org/api/graphql")
        case .ks: return URL(string: "https://www.kandrive.gov/api/graphql")
        default: return nil
        }
    }

    /// Trucker reports are where these sites put long closures.
    public static let roadLayers = ["roadReports", "roadClosures", "winterDriving", "truckersReports"]
    public static let cameraLayers = ["normalCameras"]
    public static let restAreaLayers = ["restAreas"]
    /// The hidden lines of suggested detours (Nebraska and Kansas, then Iowa). They are open road, so they must never be drawn or announced as closed.
    static let detourColors: Set<String> = ["#4287f5", "#0000ff"]

    public static func request(_ s: HazardState, layers: [String], query other: String? = nil) -> Data {
        let query = other ?? "query MapFeatures($input: MapFeaturesArgs!){ mapFeaturesQuery(input:$input){ mapFeatures{ title tooltip uri __typename "
            + "features{ id geometry properties type } ... on Event { priority description isWazeEvent lastUpdated{ timestamp } beginTime{ timestamp } } "
            + "... on Camera { active views(limit:12){ uri ... on CameraView { title url } } } } error{ message type } } }"
        // Zoom 14: below that the site groups nearby reports and leaves out what they say.
        let b = s.box
        let input: [String: Any] = ["north": b.north + 0.1, "south": b.south - 0.1, "east": b.east + 0.1, "west": b.west - 0.1,
                                    "zoom": 14, "layerSlugs": layers, "nonClusterableUris": ["dashboard"]]
        return (try? JSONSerialization.data(withJSONObject: ["query": query, "variables": ["input": input]])) ?? Data()
    }

    /// The items, and whether the server said part of the answer failed.
    static func items(_ data: Data, _ feed: String) throws -> (items: [[String: Any]], partial: Bool) {
        let root = try J.object(data, feed)
        guard let q = (root["data"] as? [String: Any])?["mapFeaturesQuery"] as? [String: Any],
              let items = q["mapFeatures"] as? [[String: Any]] else { throw HazardFeedError.notTheFeed(feed) }
        let errors = (root["errors"] as? [Any])?.isEmpty == false || q["error"] is [String: Any]
        return (items, errors)
    }

    public static func roads(_ data: Data, state: HazardState, now: Date) throws -> (reports: [RoadReport], partial: Bool) {
        let feed = "\(state.name)'s 511"
        let (items, partial) = try items(data, feed)
        // In winter every highway has a report, so an empty answer means it's broken, not that all is well.
        if items.isEmpty && (partial || Season.winterReports(now)) { throw HazardFeedError.empty(feed) }
        return (items.flatMap { reports($0, state: state) }, partial)
    }

    static func reports(_ m: [String: Any], state: HazardState) -> [RoadReport] {
        // Grouped reports, if the site still groups some.
        if m["__typename"] as? String == "Cluster" {
            return ((m["features"] as? [[String: Any]]) ?? []).flatMap { f in
                (((f["properties"] as? [String: Any])?["clustered"] as? [[String: Any]]) ?? []).flatMap { reports($0, state: state) }
            }
        }
        guard (m["isWazeEvent"] as? Bool) != true, let title = J.text(m["title"]) else { return [] }
        let uri = J.text(m["uri"]) ?? title
        var lines: [[GeoPoint]] = [], point: GeoPoint?
        for f in (m["features"] as? [[String: Any]]) ?? [] {
            if let c = J.text((f["properties"] as? [String: Any])?["strokeColor"])?.lowercased(), detourColors.contains(c) { continue }
            let g = J.geometry(f["geometry"])
            lines += g.lines
            point = point ?? g.point
        }
        guard let r = report(id: "\(state.rawValue.lowercased())-\(uri.replacingOccurrences(of: "event/", with: ""))", state: state, title: title,
                             headline: J.text(m["tooltip"]), html: J.text(m["description"]) ?? "",
                             updated: J.millis((m["lastUpdated"] as? [String: Any])?["timestamp"]),
                             starts: J.millis((m["beginTime"] as? [String: Any])?["timestamp"]), lines: lines, point: point) else { return [] }
        return [r]
    }

    /// One event, in the words this platform uses (Minnesota's newer feed says the same things).
    static func report(id: String, state: HazardState, title: String, headline: String?, html: String, updated: Date?, starts: Date?,
                       lines: [[GeoPoint]], point: GeoPoint?) -> RoadReport? {
        guard !lines.isEmpty || point != nil else { return nil }
        // Planned ones start with "STARTS JANUARY 11. "; the start date is in `starts`.
        let title = title.replacingOccurrences(of: "^STARTS [A-Z]+ \\d+\\. ", with: "", options: .regularExpression)
        let winter = html.contains("'winterDriving'") || id.contains("SEG-")
        // What it says about the road, without the comment, links and forecast after it.
        let firstPart = html.range(of: "<i>").map { String(html[..<$0.lowerBound]) } ?? html
        let text = RoadText.plain(firstPart)
        let label = title.components(separatedBy: ": ").dropFirst().joined(separator: ": ")
        let route = RoadText.route(fromTitle: title)
        let words = "\(label.isEmpty ? title : label) \(text)"
        let kind: RoadReportKind
        var cond = RoadCondition.unknown
        if RoadText.saysClosed(words) {
            kind = .closed
            cond = .closed
        } else if RoadText.saysNoTravel(words) {
            kind = .noTravel
            cond = .noTravel
        } else if winter {
            kind = .condition
            cond = RoadText.condition(label)
            if cond == .unknown { cond = RoadText.condition(text) }
        } else if RoadText.saysRampClosed(words) {
            kind = .ramp
        } else if RoadText.saysStuck(words) {
            kind = .stuck
        } else if RoadText.saysCrash(words) {
            kind = .crash
        } else if html.contains("'truckersReports'") || RoadText.isRoutine(label) {
            return nil
        } else {
            kind = .incident
        }
        let normal = cond == .normal
        let comment = html.range(of: "Comment:</i>").map { RoadText.plain(String(html[$0.upperBound...].components(separatedBy: "</p>").first ?? "")) }
        let place = RoadText.place(text)
        var detail = place.map { text.hasPrefix($0) ? String(text.dropFirst($0.count)).trimmingCharacters(in: CharacterSet(charactersIn: ". ")) : text } ?? text
        if let comment, !comment.isEmpty { detail += (detail.isEmpty ? "" : ". ") + comment }
        let about = (headline ?? "") + " " + text
        return RoadReport(id: id, state: state, kind: kind, condition: cond, ice: !normal && RoadText.saysIce(about),
                          lowVisibility: !normal && RoadText.saysLowVisibility(about), route: route, direction: RoadText.direction(title),
                          title: title.hasSuffix(".") ? String(title.dropLast()) : title, place: place, detail: detail.isEmpty ? nil : detail,
                          updated: updated, starts: starts, lines: lines.map { LineTools.simplify($0) }, point: point)
    }
}

// MARK: - Minnesota (511mn)

public enum Minnesota {
    /// Closures and incidents only (12 KB). The full list is 1.6 MB, too much for a hotspot every few minutes; the
    /// surface conditions come from Iowa DOT's copy instead.
    public static let eventsURL = URL(string: "https://api-511x-mn.carsprogram.org/events/map-features?eventClassifications=incidents&eventClassifications=closures")!

    public static func events(_ data: Data) throws -> [RoadReport] {
        try J.features(data, "Minnesota's 511").compactMap { f in
            guard let p = f["properties"] as? [String: Any], let id = J.text(p["id"]), let title = J.text(p["title"]),
                  (p["active"] as? Bool) != false else { return nil }
            let g = J.geometry(f["geometry"])
            let begin = ((p["eventReport"] as? [String: Any])?["beginTime"] as? [String: Any])?["time"]
            return CastleRock.report(id: "mn-\(id)", state: .mn, title: title, headline: J.text(p["tooltip"]).map(RoadText.plain),
                                     html: J.text(p["description"]) ?? "", updated: J.millis(p["updated"]), starts: J.millis(begin), lines: g.lines, point: g.point)
        }
    }
}

// MARK: - Iowa DOT's copy of its neighbors' winter road conditions

public enum MidwestConditions {
    static let sources: [HazardState: String] = [.nd: "North Dakota DOT", .ne: "Nebraska DOT", .sd: "South Dakota DOT", .mn: "Minnesota DOT", .ks: "Kansas DOT"]

    public static func url(_ s: HazardState) -> URL? {
        guard let name = sources[s] else { return nil }
        var c = URLComponents(string: "https://services.arcgis.com/8lRhdTsQyJpO52F1/arcgis/rest/services/Midwest_Winter_Road_Conditions_View/FeatureServer/0/query")!
        c.queryItems = [URLQueryItem(name: "where", value: "SOURCE='\(name)'"),
                        URLQueryItem(name: "outFields", value: "OBJECTID,ROUTE_NAME,SEGMENT_NAME,HEADLINE,ROAD_CONDITION,REPORT_UPDATED,FMEDATA_READ"),
                        URLQueryItem(name: "f", value: "geojson"), URLQueryItem(name: "geometryPrecision", value: "5"),
                        URLQueryItem(name: "maxAllowableOffset", value: "0.0003")]
        return c.url
    }

    /// The conditions, and when Iowa last read them from the state.
    public static func parse(_ data: Data, state: HazardState) throws -> (reports: [RoadReport], read: Date?) {
        let feats = try J.features(data, "Iowa DOT's Midwest road conditions")
        guard !feats.isEmpty else { throw HazardFeedError.empty("Iowa DOT's Midwest road conditions") }
        var read: Date?
        let out = feats.compactMap { f -> RoadReport? in
            guard let p = f["properties"] as? [String: Any] else { return nil }
            if let r = J.millis(p["FMEDATA_READ"]) { read = max(read ?? r, r) }
            let g = J.geometry(f["geometry"])
            guard !g.lines.isEmpty, let route = J.text(p["ROUTE_NAME"]) else { return nil }
            let head = J.text(p["HEADLINE"])
            var cond = head.map(RoadText.condition) ?? .unknown
            switch J.num(p["ROAD_CONDITION"]).map({ Int($0) }) {
            case 5: cond = .closed
            case 4: cond = max(cond, .noTravel)
            case 3 where cond < .covered: cond = .covered
            case 2 where cond < .partlyCovered: cond = .partlyCovered
            case 1 where cond == .unknown: cond = .normal
            default: break
            }
            return RoadReport(id: "mw-\(state.rawValue)-\(J.text(p["OBJECTID"]) ?? route)", state: state,
                              kind: cond == .closed ? .closed : cond == .noTravel ? .noTravel : .condition, condition: cond,
                              ice: head.map(RoadText.saysIce) ?? false, route: route, title: "\(route): \(head.map(RoadText.sentence) ?? cond.label)",
                              place: J.text(p["SEGMENT_NAME"]), updated: J.millis(p["REPORT_UPDATED"]), lines: g.lines)
        }
        return (out, read)
    }
}

extension RoadText {
    /// "Light Snow On Roadway" → "Light snow on roadway".
    static func sentence(_ s: String) -> String { Spoken.capitalizeFirst(s.lowercased()) }
}
