import Foundation
import ChaseKit
import StormRadioCore

// The old Apple Maps screen's overlays, as map layers: warnings, mesoscale discussions, storm reports, chasers and
// spotters, and your monitoring area. The data comes from StormRadioCore (the radio); only the drawing is new.
// The app turns its current data into GeoJSON with the `geoJSON(…)` functions and feeds the live sources.

private func textColor(_ env: MapEnvironment) -> JSONValue { env.overImagery || env.night ? "#FFFFFF" : "#1C1C1E" }
private func haloColor(_ env: MapEnvironment) -> JSONValue { env.overImagery || env.night ? "rgba(0,0,0,0.85)" : "rgba(255,255,255,0.9)" }

// MARK: - Warnings and alerts

public struct WarningsLayer: MapLayerModule {
    public static let source = MapEngineInfo.warnings
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.warnings) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Tornado", color: MapColors.red, swatch: .fill),
         MapLegendItem("Severe thunderstorm", color: MapColors.orange, swatch: .fill),
         MapLegendItem("Flash flood", color: MapColors.green, swatch: .fill),
         MapLegendItem("Winter (blizzard, snow squall…)", color: MapColors.cyan, swatch: .fill),
         MapLegendItem("Faint: outside your distances", color: MapColors.gray, swatch: .fill)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "map.warnings.fill", kind: .fill, source: Self.source,
                          layout: ["fill-sort-key": ["get", "sort"]],
                          paint: ["fill-color": ["get", "color"], "fill-opacity": ["get", "fill"]]),
            MapStyleLayer(id: "map.warnings.line", kind: .line, source: Self.source,
                          layout: ["line-sort-key": ["get", "sort"], "line-join": "round"],
                          paint: ["line-color": ["get", "color"], "line-width": ["*", ["get", "width"], .num(env.scale)]]),
        ]
    }

    /// GeoJSON for the alerts that have a polygon (up to 150, like the old map).
    public static func geoJSON(_ alerts: [MapAlert], showOutOfRange: Bool) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        let shown = alerts.filter { ($0.inRange || showOutOfRange) && $0.shape != nil }.prefix(150)
        for a in shown {
            guard let shape = a.shape else { continue }
            b.shape(shape, id: a.id, properties: [
                "id": .string(a.id), "event": .string(a.event), "title": .string(a.title),
                "color": .string(MapColors.event(a.event)), "inRange": .bool(a.inRange),
                "fill": .num(a.inRange ? 0.25 : 0.10), "width": .num(a.inRange ? 2 : 1),
                "sort": .int(a.priority * 10 + (a.event.contains("Warning") ? 5 : 0)),
            ])
        }
        return b
    }

    /// The card for an alert under the finger.
    public static func card(for a: MapAlert) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = []
        if a.inside { rows.append(.init("Where", "You're inside it")) }
        else if let d = a.distanceMiles, let b = a.bearing {
            rows.append(.init("Where", "\(Int(d.rounded())) mi \(Compass.abbreviation(for: b)) of you"))
        }
        if a.inPath {
            rows.append(.init("Path", a.etaMinutes.map { "Headed your way, about \(Int($0.rounded())) min" } ?? "Headed your way"))
        }
        if let ends = a.ends { rows.append(.init("Until", Self.clock(ends))) }
        if !a.sender.isEmpty { rows.append(.init("From", a.sender)) }
        var actions: [MapDetailCard.Action] = [.init("Details", systemImage: "doc.text", .route("alert:\(a.id)"))]
        if let link = a.link { actions.append(.init("Open on the web", systemImage: "safari", .openURL(link))) }
        return MapDetailCard(id: "alert:\(a.id)", title: a.event, subtitle: a.area,
                             systemImage: a.event.contains("Tornado") ? "tornado" : "exclamationmark.triangle.fill",
                             color: MapColors.event(a.event), rows: rows, actions: actions, layerID: MapEngineInfo.warnings)
    }

    static func clock(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }
}

// MARK: - Mesoscale discussions

public struct MDLayer: MapLayerModule {
    public static let source = MapEngineInfo.mds
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.mds) }
    public var presets: Set<String> { [MapPreset.chaseID] }
    public var legend: [MapLegendItem] { [MapLegendItem("Mesoscale discussion (last 4 hours)", color: MapColors.blue, swatch: .dashed)] }
    public var images: [MapImage] { [MapImage(name: "map-md", systemName: "doc.text.magnifyingglass", background: MapColors.blue, size: 24)] }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "map.mds.line", kind: .line, source: Self.source, filter: ["==", ["geometry-type"], "LineString"],
                          paint: ["line-color": .string(MapColors.blue), "line-width": .num(2 * env.scale), "line-dasharray": [3, 2]]),
            MapStyleLayer(id: "map.mds.label", kind: .symbol, source: Self.source, filter: ["==", ["geometry-type"], "Point"],
                          layout: ["icon-image": "map-md", "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "text-field": ["get", "label"], "text-font": MapFonts.bold, "text-size": .num(12 * env.scale),
                                   "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                          paint: ["text-color": textColor(env), "text-halo-color": haloColor(env), "text-halo-width": 1.5]),
        ]
    }

    public static func geoJSON(_ mds: [MesoscaleDiscussion], now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for md in mds where now.timeIntervalSince(md.issued) < 4 * 3600 && md.polygon.count >= 3 {
            let props: [String: JSONValue] = ["id": .string(md.id), "label": .string("MD \(md.number)")]
            b.line(md.polygon + [md.polygon[0]], id: md.id, properties: props)
            if let c = Geo.centroid(GeoShape(ring: md.polygon)) { b.point(c, id: md.id + ".label", properties: props) }
        }
        return b
    }

    public static func card(for md: MesoscaleDiscussion) -> MapDetailCard {
        var rows: [MapDetailCard.Row] = [.init("Issued", WarningsLayer.clock(md.issued))]
        if !md.concerning.isEmpty { rows.append(.init("Concerning", md.concerning)) }
        if let p = md.watchProbability { rows.append(.init("Watch chance", "\(p)%")) }
        var actions: [MapDetailCard.Action] = [.init("Read it to me", systemImage: "speaker.wave.2", .speak(md.summary.isEmpty ? md.discussion : md.summary))]
        if let link = md.link { actions.append(.init("Open at S P C", systemImage: "safari", .openURL(link))) }
        return MapDetailCard(id: "md:\(md.id)", title: "Mesoscale discussion \(md.number)", subtitle: md.areasAffected,
                             systemImage: "doc.text.magnifyingglass", color: MapColors.blue, rows: rows,
                             text: md.summary.isEmpty ? nil : md.summary, actions: actions, layerID: MapEngineInfo.mds)
    }
}

// MARK: - Storm reports

public struct ReportsLayer: MapLayerModule {
    public static let source = MapEngineInfo.reports
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.reports) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID, MapPreset.nightID] }

    public var legend: [MapLegendItem] {
        [ReportCategory.tornado, .funnelCloud, .hail, .flashFlood].map {
            MapLegendItem($0.label, color: MapColors.report($0), swatch: .icon, systemName: MapColors.reportIcon($0))
        } + [
            MapLegendItem("Wind gust", color: ReportPinColor.wind, swatch: .icon, systemName: MapColors.reportIcon(.windGust)),
            MapLegendItem("Wind damage", color: ReportPinColor.windDamage, swatch: .icon, systemName: MapColors.reportIcon(.windDamage)),
            MapLegendItem("Snow", color: ReportPinColor.snow, swatch: .icon, systemName: MapColors.reportIcon(.snow)),
            MapLegendItem("Ice or freezing rain", color: ReportPinColor.ice, swatch: .icon, systemName: MapColors.reportIcon(.snow)),
            MapLegendItem("Sleet", color: ReportPinColor.sleet, swatch: .icon, systemName: MapColors.reportIcon(.snow)),
            MapLegendItem("Blizzard or blowing snow", color: ReportPinColor.blizzard, swatch: .icon, systemName: MapColors.reportIcon(.snow)),
            MapLegendItem("Big pin, white ring: from the N W S", color: MapColors.white, swatch: .dot),
            MapLegendItem("Small pin, black ring: spotter or mPING, not checked", color: MapColors.black, swatch: .dot),
        ]
    }

    public var images: [MapImage] {
        ReportCategory.allCases.map { MapImage(name: Self.imageName($0), systemName: MapColors.reportIcon($0), size: 13) }
    }

    static func imageName(_ c: ReportCategory) -> String { "map-report-\(c.rawValue)" }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "map.reports.dot", kind: .circle, source: Self.source,
                          layout: ["circle-sort-key": ["get", "sort"]],
                          paint: ["circle-color": ["get", "color"],
                                  "circle-radius": ["case", ["get", "official"], .num(11 * env.scale), .num(8.5 * env.scale)],
                                  "circle-opacity": ["case", ["get", "old"], 0.65, 1],
                                  "circle-stroke-color": ["case", ["get", "official"], "#FFFFFF", "#000000"], "circle-stroke-width": 1.5]),
            MapStyleLayer(id: "map.reports.icon", kind: .symbol, source: Self.source,
                          layout: ["icon-image": ["get", "icon"], "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "icon-ignore-placement": true, "symbol-sort-key": ["get", "sort"],
                                   "text-field": ["step", ["zoom"], "", 5, ["get", "short"], 9, ["get", "label"]], "text-font": MapFonts.bold,
                                   "text-size": .num(12 * env.scale), "text-offset": [0, 1.0], "text-anchor": "top", "text-optional": true],
                          paint: ["text-color": textColor(env), "text-halo-color": haloColor(env), "text-halo-width": 1.5]),
        ]
    }

    public func card(for feature: MapFeature) -> MapDetailCard? {
        feature.string("id").flatMap { MapReportStore.shared.report($0) }.map { Self.card(for: $0) }
    }

    /// Reports from the last few hours (with the radio off nothing else takes old ones away). Ones over 3 hours old are
    /// a little see-through.
    public static func geoJSON(_ reports: [StormReport], maxAgeHours: Double = 3, limit: Int = 200, now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for r in reports.lazy.filter({ now.timeIntervalSince($0.eventTime) <= maxAgeHours * 3600 }).prefix(limit) {
            // Bigger amounts and official reports sit on top.
            var sort = r.category == .tornado ? 1000 : (r.category == .hail ? 500 : 100)
            if !r.isVisibility { sort += Int(min(99, max(0, r.magnitude ?? 0))) }
            if r.isOfficial { sort += 100 }
            b.point(r.point, id: r.id, properties: [
                "id": .string(r.id), "label": .string(r.shortTitle), "color": .string(ReportPinColor.color(r)),
                "short": .string(r.pinAmount ?? ""), "official": .bool(r.isOfficial),
                "old": .bool(now.timeIntervalSince(r.eventTime) > 3 * 3600),
                "icon": .string(imageName(r.category)), "sort": .int(sort),
            ])
        }
        return b
    }

    public static func card(for r: StormReport, now: Date = Date()) -> MapDetailCard {
        let minutes = Int(now.timeIntervalSince(r.eventTime) / 60)
        let age = minutes < 1 ? "" : minutes < 90 ? " (\(minutes) min ago)" : " (\(Int((Double(minutes) / 60).rounded())) hr ago)"
        var rows: [MapDetailCard.Row] = [.init("When", WarningsLayer.clock(r.eventTime) + age)]
        if let amount = r.amountText {
            rows.append(.init("Size", amount
                + (r.measured == true ? " (measured)" : r.measured == false ? " (estimated)" : "")))
        }
        let place = [r.place, r.county.map { "\($0) County" }, r.state].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        if let d = MapYou.shared.distanceText(to: r.point) { rows.append(.init("From you", d)) }
        if let who = r.reporter, !who.isEmpty { rows.append(.init("Reported by", who)) }
        rows.append(.init("Source", r.source.label + (r.office.map { " (\($0))" } ?? "")))
        let spoken = "\(r.typeText) \(place.isEmpty ? "" : "near \(place)"). \(r.remark ?? "")"
        return MapDetailCard(id: "report:\(r.id)", title: r.shortTitle, subtitle: place.isEmpty ? nil : place,
                             systemImage: MapColors.reportIcon(r.category), color: ReportPinColor.color(r), rows: rows,
                             text: r.remark, actions: [.init("Read it to me", systemImage: "speaker.wave.2", .speak(spoken)),
                                                       .init("Directions", systemImage: "car", .directions(r.point))],
                             layerID: MapEngineInfo.reports)
    }
}

// MARK: - Chasers and spotters

public struct ChasersLayer: MapLayerModule {
    public static let source = MapEngineInfo.chasers
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.chasers) }
    public var presets: Set<String> { [MapPreset.chaseID] }

    public var legend: [MapLegendItem] {
        [MapLegendItem("Chaser you follow", color: MapColors.blue, swatch: .icon, systemName: "person.crop.circle.fill"),
         MapLegendItem("…live now", color: MapColors.red, swatch: .icon, systemName: "video.circle.fill"),
         MapLegendItem("Spotter streaming", color: MapColors.red, swatch: .dot),
         MapLegendItem("Spotter", color: MapColors.cyan, swatch: .dot)]
    }

    public var images: [MapImage] {
        [MapImage(name: "map-chaser", systemName: "person.crop.circle.fill", color: "#FFFFFF", background: MapColors.blue, size: 28),
         MapImage(name: "map-chaser-live", systemName: "video.circle.fill", color: "#FFFFFF", background: MapColors.red, size: 28)]
    }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "map.chasers.spotter", kind: .circle, source: Self.source, filter: ["==", ["get", "kind"], "spotter"],
                          paint: ["circle-color": ["case", ["get", "stream"], .string(MapColors.red), .string(MapColors.cyan)],
                                  "circle-radius": .num(4.5 * env.scale), "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 1]),
            MapStyleLayer(id: "map.chasers.spotter-name", kind: .symbol, source: Self.source, minzoom: 7,
                          filter: ["all", ["==", ["get", "kind"], "spotter"], ["get", "stream"]],
                          layout: ["text-field": ["get", "name"], "text-font": MapFonts.regular, "text-size": .num(11 * env.scale),
                                   "text-offset": [0, 0.9], "text-anchor": "top", "text-optional": true],
                          paint: ["text-color": textColor(env), "text-halo-color": haloColor(env), "text-halo-width": 1.5]),
            MapStyleLayer(id: "map.chasers.followed", kind: .symbol, source: Self.source, filter: ["==", ["get", "kind"], "followed"],
                          layout: ["icon-image": ["case", ["get", "live"], "map-chaser-live", "map-chaser"],
                                   "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "text-field": ["get", "name"], "text-font": MapFonts.bold, "text-size": .num(12 * env.scale),
                                   "text-offset": [0, 1.5], "text-anchor": "top", "text-optional": true],
                          paint: ["text-color": textColor(env), "text-halo-color": haloColor(env), "text-halo-width": 1.5]),
        ]
    }

    /// Followed chasers (when they share a position) and other SpotterNetwork spotters within your spotter radius,
    /// seen in the last 6 hours (up to 200), like the old map.
    public static func geoJSON(followed: [ChaserState], spotters: [SpotterPosition], reference: GeoPoint?, settings: ChaserSettings,
                               now: Date = Date()) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        let withPosition = followed.filter { $0.position != nil }
        let followedNames = Set(withPosition.compactMap { $0.position?.name })
        if settings.showSpotters, let ref = reference {
            let others = spotters.filter { s in
                !followedNames.contains(s.name) && (s.time.map { now.timeIntervalSince($0) < 6 * 3600 } ?? false)
                    && Geo.distanceMiles(ref, s.point) <= settings.spotterRadiusMiles
            }.prefix(200)
            for s in others {
                b.point(s.point, id: "spotter:\(s.id)", properties: [
                    "kind": "spotter", "name": .string(s.name), "stream": .bool(s.hasStream), "web": .string(s.webURL?.absoluteString ?? ""),
                    "time": .string(s.time.map(ISO8601.string) ?? ""), "note": .string(s.note ?? ""),
                ])
            }
        }
        for st in withPosition {
            guard let p = st.position else { continue }
            b.point(p.point, id: "chaser:\(st.chaser.id)", properties: [
                "kind": "followed", "name": .string(st.chaser.name), "chaserID": .string(st.chaser.id), "live": .bool(st.live != nil),
            ])
        }
        return b
    }

    public func card(for feature: MapFeature) -> MapDetailCard? {
        let name = feature.string("name") ?? "Spotter"
        if feature.string("kind") == "followed", let id = feature.string("chaserID") {
            let live = feature.bool("live") ?? false
            return MapDetailCard(id: "chaser:\(id)", title: name, subtitle: live ? "Live now" : "Chaser you follow",
                                 systemImage: live ? "video.circle.fill" : "person.crop.circle.fill",
                                 color: live ? MapColors.red : MapColors.blue,
                                 actions: [.init("Open", systemImage: "person.crop.circle", .route("chaser:\(id)"))],
                                 layerID: MapEngineInfo.chasers)
        }
        var rows: [MapDetailCard.Row] = []
        if let t = feature.string("time").flatMap(ISO8601.parse) { rows.append(.init("Position", WarningsLayer.clock(t))) }
        if let note = feature.string("note"), !note.isEmpty { rows.append(.init("Note", note)) }
        var actions: [MapDetailCard.Action] = []
        if let w = feature.string("web"), let url = URL(string: w), !w.isEmpty {
            actions.append(.init("Open their stream or page", systemImage: "play.rectangle", .openURL(url)))
        }
        return MapDetailCard(id: "spotter:\(name)", title: name, subtitle: "SpotterNetwork spotter",
                             systemImage: "person.wave.2", color: (feature.bool("stream") ?? false) ? MapColors.red : MapColors.cyan,
                             rows: rows, actions: actions, layerID: MapEngineInfo.chasers)
    }
}

// MARK: - Monitoring area

public struct AreaLayer: MapLayerModule {
    public static let source = MapEngineInfo.area
    public init() {}

    public var info: MapLayerInfo { MapEngineInfo.layer(MapEngineInfo.area) }
    public var presets: Set<String> { [MapPreset.chaseID, MapPreset.winterID] }
    public var legend: [MapLegendItem] { [MapLegendItem("The area the radio watches", color: MapColors.white, swatch: .dashed)] }
    public var images: [MapImage] { [MapImage(name: "map-pin", systemName: "mappin.circle.fill", color: "#FFFFFF", background: MapColors.red, size: 26)] }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [
            MapStyleLayer(id: "map.area.line", kind: .line, source: Self.source, filter: ["==", ["geometry-type"], "LineString"],
                          paint: ["line-color": env.pick(onImagery: "#FFFFFF", onMap: "#3A3A3C"), "line-opacity": 0.75,
                                  "line-width": .num(1.5 * env.scale), "line-dasharray": [2, 2]]),
            MapStyleLayer(id: "map.area.pin", kind: .symbol, source: Self.source, filter: ["==", ["geometry-type"], "Point"],
                          layout: ["icon-image": "map-pin", "icon-size": .num(env.scale), "icon-allow-overlap": true,
                                   "text-field": ["get", "name"], "text-font": MapFonts.bold, "text-size": .num(12 * env.scale),
                                   "text-offset": [0, 1.4], "text-anchor": "top", "text-optional": true],
                          paint: ["text-color": textColor(env), "text-halo-color": haloColor(env), "text-halo-width": 1.5]),
        ]
    }

    /// The radio's area: your custom polygon, or the radius circle around your reference point; plus the fixed point.
    public static func geoJSON(location loc: LocationSettings, reference: GeoPoint?) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        if loc.areaMode == .polygon, loc.polygon.count >= 3 {
            b.line(loc.polygon + [loc.polygon[0]], id: "area", properties: ["name": .string(loc.polygonName)])
        } else if let ref = reference {
            let ring = Geo.circle(center: ref, radiusMiles: loc.radiusMiles, segments: 96)
            b.line(ring + [ring[0]], id: "area", properties: [:])
        }
        if loc.mode == .fixed, let p = loc.fixedPoint {
            b.point(p, id: "fixed", properties: ["name": .string(loc.fixedName.isEmpty ? "Fixed point" : loc.fixedName)])
        }
        return b
    }
}

// MARK: - Where am I relative to the storm

public enum StormRelative {
    /// The alert to show for "where am I relative to the storm": one you're in the path of, then one you're inside,
    /// then the nearest warning, then the nearest alert with a polygon.
    public static func target(_ alerts: [MapAlert]) -> MapAlert? {
        let shaped = alerts.filter { $0.shape != nil }
        if let p = shaped.filter({ $0.inPath }).max(by: { $0.priority < $1.priority }) { return p }
        if let i = shaped.filter({ $0.inside }).max(by: { $0.priority < $1.priority }) { return i }
        let near = { (a: MapAlert, b: MapAlert) in (a.distanceMiles ?? .infinity) < (b.distanceMiles ?? .infinity) }
        if let w = shaped.filter({ $0.event.contains("Warning") }).min(by: near) { return w }
        return shaped.min(by: near)
    }

    /// One plain sentence: "Tornado Warning: 8 miles northwest of you, headed your way in about 20 minutes."
    public static func describe(_ a: MapAlert) -> String {
        var s = a.event + ": "
        if a.inside {
            s += "you're inside it"
        } else if let d = a.distanceMiles, let b = a.bearing {
            let miles = Int(d.rounded())
            s += "\(miles) \(miles == 1 ? "mile" : "miles") \(Compass.name(for: b)) of you"
        } else {
            s += "distance unknown"
        }
        if a.inPath {
            s += a.etaMinutes.map { ", headed your way in about \(Int($0.rounded())) minutes" } ?? ", headed your way"
        }
        return s + "."
    }
}

/// What the map needs from one of the radio's active alerts (`ActiveAlertInfo`), as a plain value.
public struct MapAlert: Identifiable, Hashable, Sendable {
    public var id: String
    public var event: String
    public var title: String
    public var area: String
    public var sender: String
    public var shape: GeoShape?
    public var inRange: Bool
    public var inside: Bool
    public var distanceMiles: Double?
    /// Bearing from you to the alert, degrees.
    public var bearing: Double?
    public var inPath: Bool
    public var etaMinutes: Double?
    public var priority: Int
    public var ends: Date?
    public var link: URL?

    public init(id: String, event: String, title: String, area: String = "", sender: String = "", shape: GeoShape?,
                inRange: Bool = true, inside: Bool = false, distanceMiles: Double? = nil, bearing: Double? = nil, inPath: Bool = false,
                etaMinutes: Double? = nil, priority: Int = 5, ends: Date? = nil, link: URL? = nil) {
        self.id = id
        self.event = event
        self.title = title
        self.area = area
        self.sender = sender
        self.shape = shape
        self.inRange = inRange
        self.inside = inside
        self.distanceMiles = distanceMiles
        self.bearing = bearing
        self.inPath = inPath
        self.etaMinutes = etaMinutes
        self.priority = priority
        self.ends = ends
        self.link = link
    }

    public init(_ info: ActiveAlertInfo) {
        self.init(id: info.id, event: info.alert.event, title: info.title, area: info.alert.areaDesc, sender: info.alert.senderName,
                  shape: info.alert.geometry, inRange: info.inRange, inside: info.inside, distanceMiles: info.distanceMiles,
                  bearing: info.bearing, inPath: info.path?.inPath ?? false, etaMinutes: info.path?.etaMinutes,
                  priority: info.priority, ends: info.alert.ends ?? info.alert.expires, link: info.alert.webLink)
    }
}
