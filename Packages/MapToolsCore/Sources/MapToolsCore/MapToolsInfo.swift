import Foundation
import ChaseKit
import MapCore
import StormRadioCore

/// Module manifest and ids (registered by `App/Features/MapTools/MapToolsModule.swift`).
public enum MapToolsInfo {
    public static let moduleID = "maptools"
    /// The routing roads' own download, so the roads layers' files stay as they are.
    public static let routingID = "routing"
    public static let section = "chase.escape"
    public static let settingsPage = "maptools.settings"
    public static let trafficJob = "maptools.traffic"
    public static let signalJob = "maptools.signal"

    public static let routes = "maptools.routes"
    public static let traffic = "maptools.traffic"
    public static let signal = "maptools.signal"

    public static let layers: [MapLayerInfo] = [
        MapLayerInfo(id: routes, title: "Escape and intercept routes", group: .tools, systemImage: "arrow.triangle.turn.up.right.diamond",
                     defaultVisible: true, offline: true, order: 20),
        MapLayerInfo(id: traffic, title: "Chaser traffic", group: .tools, systemImage: "car.2", order: 30),
        MapLayerInfo(id: signal, title: "My cell signal", group: .tools, systemImage: "antenna.radiowaves.left.and.right", offline: true, order: 40),
    ]

    public static func layer(_ id: String) -> MapLayerInfo { layers.first { $0.id == id }! }

    /// GitHub release `layers-routing`.
    public static let package = LayerPackage(
        id: routingID, title: "Routing roads",
        detail: "Every public road, joined up, so escape routes and intercepts work with no signal. Get each state you chase in, and the ones next to it.")

    /// "routing-nd.json" → "ND".
    public static func state(ofFile name: String) -> String? {
        guard name.hasPrefix("routing-"), name.hasSuffix(".json") else { return nil }
        let s = name.dropFirst(8).dropLast(5)
        return s.count == 2 ? s.uppercased() : nil
    }

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Map tools",
        sections: [ModuleSection(id: section, tab: .chase, title: "Escape & intercept", systemImage: "arrow.triangle.turn.up.right.diamond", order: 5)],
        settingsPages: [SettingsPage(id: settingsPage, title: "Escape & intercept", systemImage: "arrow.triangle.turn.up.right.diamond", order: 35)],
        mapLayers: layers,
        jobs: [
            BackgroundJob(id: trafficJob, title: "Chaser positions near storms", everySeconds: 180, dataUse: .light),
            BackgroundJob(id: signalJob, title: "Cell signal map", everySeconds: 600, dataUse: .none, onlyWhileMonitoring: false),
        ])
}

public struct MapToolsSettings: ModuleSettings {
    public static let moduleID = MapToolsInfo.moduleID
    public static let defaults = MapToolsSettings()

    public var rules: RoadRules
    public var intercept: InterceptPlan.Options
    public var tankGallons: Double
    public var mpg: Double
    /// Say it when the road ahead goes into a storm's core or hook side.
    public var stormSideAlerts: Bool
    public var busyRoadAlerts: Bool
    public var deadZoneAlerts: Bool

    public init(rules: RoadRules = RoadRules(), intercept: InterceptPlan.Options = .init(), tankGallons: Double = 28, mpg: Double = 14,
                stormSideAlerts: Bool = true, busyRoadAlerts: Bool = true, deadZoneAlerts: Bool = true) {
        self.rules = rules
        self.intercept = intercept
        self.tankGallons = tankGallons
        self.mpg = mpg
        self.stormSideAlerts = stormSideAlerts
        self.busyRoadAlerts = busyRoadAlerts
        self.deadZoneAlerts = deadZoneAlerts
    }
}

/// What the layers and driving alerts read. The app's `MapToolsCenter` fills it.
public final class MapToolsStore: @unchecked Sendable {
    private let lock = NSLock()
    private var _settings = MapToolsSettings(), _storms: [TrackedStorm] = [], _cars: [ChaserTraffic.Car] = [], _spots: [SignalMap.Spot] = []
    private var _network: RoadNetwork?

    public init() {}

    private func read<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    public var settings: MapToolsSettings { get { read { _settings } } set { read { _settings = newValue } } }
    public var storms: [TrackedStorm] { get { read { _storms } } set { read { _storms = newValue } } }
    public var cars: [ChaserTraffic.Car] { get { read { _cars } } set { read { _cars = newValue } } }
    public var spots: [SignalMap.Spot] { get { read { _spots } } set { read { _spots = newValue } } }
    public var network: RoadNetwork? { get { read { _network } } set { read { _network = newValue } } }
}

// MARK: - Layers

/// The routes picked in Escape or Intercept, the storm's path, and the driving alerts.
public struct ToolRoutesLayer: MapLayerModule {
    public static let source = MapToolsInfo.routes
    public let info = MapToolsInfo.layer(MapToolsInfo.routes)
    public let presets: Set<String> = ["chase", "winter", "night"]  // the way-out alerts only work while this layer is on
    public let legend = [MapLegendItem("Route shown from Escape or Intercept", color: "#0A84FF"),
                         MapLegendItem("Its unpaved parts", color: "#FF9F0A", swatch: .dashed),
                         MapLegendItem("Where the storm's danger area may be in the next hour", color: "#FF3B30", swatch: .fill)]
    let store: MapToolsStore

    public init(store: MapToolsStore) { self.store = store }

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        let line: [String: JSONValue] = ["line-cap": "round", "line-join": "round"]
        return [
            MapStyleLayer(id: "\(info.id).threat", kind: .fill, source: Self.source, filter: ["==", ["get", "kind"], "threat"],
                          paint: ["fill-color": "#FF3B30", "fill-opacity": 0.12]),
            MapStyleLayer(id: "\(info.id).path", kind: .line, source: Self.source, filter: ["==", ["get", "kind"], "path"],
                          layout: line, paint: ["line-color": "#FF3B30", "line-width": 3, "line-dasharray": [2, 2]]),
            MapStyleLayer(id: "\(info.id).case", kind: .line, source: Self.source, filter: ["==", ["get", "kind"], "route"],
                          layout: line, paint: ["line-color": "#FFFFFF", "line-width": 9]),
            MapStyleLayer(id: "\(info.id).line", kind: .line, source: Self.source, filter: ["==", ["get", "kind"], "route"],
                          layout: line, paint: ["line-color": "#0A84FF", "line-width": 6]),
            MapStyleLayer(id: "\(info.id).unpaved", kind: .line, source: Self.source, filter: ["==", ["get", "kind"], "unpaved"],
                          paint: ["line-color": "#FF9F0A", "line-width": 6, "line-dasharray": [1.5, 1]]),
            MapStyleLayer(id: "\(info.id).end", kind: .circle, source: Self.source, filter: ["==", ["get", "kind"], "end"],
                          paint: ["circle-color": "#0A84FF", "circle-radius": 9, "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 3]),
        ]
    }

    public static func geoJSON(route: Route?, storm: TrackedStorm?, network: RoadNetwork?, now: Date) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        if let storm, storm.age(now: now) <= TrackedStorm.uselessAfter {
            let threat = StormThreat(storm: storm, depart: now)
            for t in stride(from: 0.0, through: 3600, by: 600) {
                for c in storm.motion == .moving ? storm.positions(at: now.addingTimeInterval(t)) : (t == 0 ? storm.points : []) {
                    let ring = stride(from: 0.0, to: 360, by: 15).map { Geo.destination(from: c, bearingDegrees: $0, miles: threat.radius(t)) }
                    b.shape(GeoShape(ring: ring), properties: ["kind": "threat"])
                    // Its hook side: back and to the right.
                    if storm.motion == .moving, let d = storm.towardDegrees {
                        let miles = StormThreat.hookMiles + threat.radius(t) - StormThreat.coreMiles
                        let side = [c] + stride(from: 90.0, through: 180, by: 15).map { Geo.destination(from: c, bearingDegrees: Geo.normalizeDegrees(d + $0), miles: miles) }
                        b.shape(GeoShape(ring: side), properties: ["kind": "threat"])
                    }
                }
            }
            if let edge = storm.outline(at: now) { b.shape(GeoShape(ring: edge), properties: ["kind": "threat"]) }
            if storm.motion == .moving, let a = storm.positions(at: now).first, let z = storm.positions(at: now.addingTimeInterval(3600)).first {
                b.line([a, z], properties: ["kind": "path"])
            }
        }
        if let route {
            b.line(route.line, properties: ["kind": "route"])
            if let network {
                for s in route.edges.dropFirst().dropLast() where network.surface(edge: s.edge) != .paved {
                    b.line(network.line(edge: s.edge), properties: ["kind": "unpaved"])
                }
            }
            b.point(route.end, properties: ["kind": "end"])
        }
        return b
    }

    /// Tapping a storm (inside its warning, or near a radar storm's middle): ways out and places ahead of it.
    public func cards(at point: GeoPoint, zoom: Double) -> [MapDetailCard] { card(at: point, now: Date()).map { [$0] } ?? [] }

    func card(at point: GeoPoint, now: Date) -> MapDetailCard? {
        var best: (storm: TrackedStorm, miles: Double)?
        for s in store.storms where s.age(now: now) <= TrackedStorm.uselessAfter {
            let miles = s.positions(at: now).map { Geo.distanceMiles($0, point) }.min() ?? .infinity
            guard miles <= 4 || s.outline(at: now).map({ Geo.contains(GeoShape(ring: $0), point) }) ?? false || s.polygon.map({ Geo.contains($0, point) }) ?? false else { continue }
            if miles < best?.miles ?? .infinity { best = (s, miles) }
        }
        guard let s = best?.storm else { return nil }
        return MapDetailCard(id: "maptools.storm.\(s.id)", title: s.title, subtitle: s.motionText(now: now), systemImage: "arrow.triangle.turn.up.right.diamond",
                             color: "#FF3B30", actions: [.init("Escape or intercept", systemImage: "arrow.triangle.turn.up.right.diamond", .route("\(MapToolsInfo.moduleID):\(s.id)"))])
    }

    // MARK: Driving alerts

    /// Storm data older than this isn't used while driving.
    static let freshStorm: TimeInterval = 10 * 60

    public func drivingAlerts(_ ahead: AheadContext) -> [DrivingAlert] {
        let s = store.settings
        guard ahead.speedMPH >= 15 else { return [] }
        let lookMiles = max(10, ahead.speedMPH / 4)
        let road = store.network?.ahead(from: ahead.position, heading: ahead.heading, miles: lookMiles)
        let line = road ?? RoadAhead(from: ahead.position, heading: ahead.heading, miles: lookMiles)
        var out: [DrivingAlert] = []
        if s.stormSideAlerts {
            let drive = Route(id: "ahead", depart: ahead.time, points: zip(line.line, line.miles).map { .init(point: $0, seconds: $1 / ahead.speedMPH * 3600) },
                              legs: [], miles: line.miles.last ?? 0, seconds: (line.miles.last ?? 0) / ahead.speedMPH * 3600, milesBySurface: [:],
                              cautions: [], notChecked: [], edges: [])
            var worst: (w: StormSide.Warning, storm: TrackedStorm)?
            for storm in store.storms where storm.age(now: ahead.time) <= Self.freshStorm && storm.positions(at: ahead.time).contains(where: { Geo.distanceMiles($0, ahead.position) < 60 }) {
                if case .warnings(let w) = StormSide.check(drive, storm: storm, now: ahead.time), let first = w.first,
                   first.zone > worst?.w.zone ?? .front || worst == nil { worst = (first, storm) }
            }
            if let (w, storm) = worst {
                let min = Int((w.at.seconds / 60).rounded()), when = min < 1 ? "now" : min == 1 ? "in 1 minute" : "in \(min) minutes"
                let what: String
                switch w.zone {
                case .hook: what = "goes into the back right side of a storm, where a tornado may be"
                case .core: what = "goes into or right next to a storm's core"
                case .front: what = "crosses close in front of a storm"
                }
                out.append(DrivingAlert(id: "maptools.side.\(storm.id).\(w.zone.rawValue)", title: "\(w.zone.title) · \(min < 1 ? "now" : "\(min) min")",
                                        spoken: "Caution. This road \(what) \(when).", miles: w.at.seconds / 3600 * ahead.speedMPH,
                                        systemImage: "tornado", color: "#FF3B30", priority: 3))
            }
        }
        if s.busyRoadAlerts, let b = ChaserTraffic.busy(store.cars, ahead: line, now: ahead.time) {
            out.append(DrivingAlert(id: "maptools.busy.\(b.road)", title: "Busy road · \(b.cars) chasers · \(RouteWords.miles(b.miles))",
                                    spoken: "Busy road ahead. \(b.cars) chasers share their position there, and there are likely more.",
                                    miles: b.miles, systemImage: "car.2.fill", priority: 2))
        }
        if s.deadZoneAlerts, let z = SignalMap.deadZone(store.spots, ahead: line, now: ahead.time) {
            let at = line.line.last.map { "\(Int($0.lat * 10)).\(Int($0.lon * 10))" } ?? ""
            out.append(DrivingAlert(id: "maptools.dead.\(line.road).\(at)", title: "No data ahead before · \(RouteWords.miles(z.miles))",
                                    spoken: "Your phone lost data on this road before, \(Int(z.miles.rounded(.up))) miles ahead.",
                                    miles: z.miles, systemImage: "antenna.radiowaves.left.and.right.slash", color: "#8E8E93", priority: 1))
        }
        return out
    }
}

/// How crowded the roads are with chasers who share their position.
public struct ChaserTrafficLayer: MapLayerModule {
    public static let source = MapToolsInfo.traffic
    public let info = MapToolsInfo.layer(MapToolsInfo.traffic)
    public let legend = [MapLegendItem("Chasers in the last 20 minutes (only those who share their position)", color: "#FF3B30", swatch: .fill)]

    public init() {}

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).heat", kind: .heatmap, source: Self.source, paint: [
            "heatmap-radius": ["interpolate", ["linear"], ["zoom"], 5, 12, 9, 30, 12, 50],
            "heatmap-weight": 0.35,
            "heatmap-opacity": 0.6,
            "heatmap-color": ["interpolate", ["linear"], ["heatmap-density"], 0, "rgba(0,0,0,0)", 0.2, "#FFD60A", 0.6, "#FF9F0A", 1, "#FF3B30"],
        ], zone: .shapes)]
    }

    public static func geoJSON(_ cars: [ChaserTraffic.Car], now: Date) -> GeoJSONBuilder {
        var b = GeoJSONBuilder()
        for c in ChaserTraffic.recent(cars, now: now) { b.point(c.point) }
        return b
    }
}

/// Where your own phone had data, was slow, or had none (from the chase log's connection checks).
public struct CellSignalLayer: MapLayerModule {
    public static let source = MapToolsInfo.signal
    public let info = MapToolsInfo.layer(MapToolsInfo.signal)
    public let legend = [MapLegendItem("Data worked", color: "#34C759", swatch: .dot), MapLegendItem("Slow", color: "#FFCC00", swatch: .dot),
                         MapLegendItem("No data", color: "#FF3B30", swatch: .dot)]

    public init() {}

    public func sources(in env: MapEnvironment) -> [MapSource] { [.liveGeoJSON(Self.source)] }

    public func styleLayers(in env: MapEnvironment) -> [MapStyleLayer] {
        [MapStyleLayer(id: "\(info.id).dots", kind: .circle, source: Self.source, paint: [
            "circle-radius": ["interpolate", ["linear"], ["zoom"], 5, 2, 10, 5, 14, 8],
            "circle-color": ["match", ["get", "q"], "good", "#34C759", "slow", "#FFCC00", "#FF3B30"],
            "circle-stroke-color": "#FFFFFF", "circle-stroke-width": 0.5,
        ])]
    }

    public func card(for feature: MapFeature) -> MapDetailCard? {
        guard let q = feature.string("q"), let when = feature.string("when") else { return nil }
        return MapDetailCard(id: "signal.\(when)", title: q == "good" ? "Data worked here" : q == "slow" ? "Data was slow here" : "No data here",
                             subtitle: when, systemImage: "antenna.radiowaves.left.and.right",
                             color: q == "good" ? "#34C759" : q == "slow" ? "#FFCC00" : "#FF3B30",
                             text: "From your own device's check at that time. It can differ by carrier, weather and how busy the tower is.")
    }

    /// One dot per ~quarter mile: the newest check there.
    public static func geoJSON(_ spots: [SignalMap.Spot], timeZone: TimeZone = .current) -> GeoJSONBuilder {
        var newest: [String: SignalMap.Spot] = [:]
        for s in spots {
            let k = "\(Int((s.point.lat * 250).rounded())),\(Int((s.point.lon * 190).rounded()))"
            if s.time > newest[k]?.time ?? .distantPast { newest[k] = s }
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "MMM d yyyy, h:mm a"
        var b = GeoJSONBuilder()
        for s in newest.values.sorted(by: { $0.time < $1.time }) {
            b.point(s.point, properties: ["q": .string(SignalMap.quality(s).rawValue), "when": .string(f.string(from: s.time))])
        }
        return b
    }
}

/// Which states' roads to load around a place.
public enum StateBoxes {
    /// South, west, north, east of each state the routing roads come in, a little wide.
    static let boxes: [String: (Double, Double, Double, Double)] = [
        "ND": (45.9, -104.1, 49.1, -96.5), "SD": (42.4, -104.1, 46.0, -96.4), "NE": (39.9, -104.1, 43.1, -95.3),
        "MN": (43.4, -97.3, 49.5, -89.4), "IA": (40.3, -96.7, 43.6, -90.1), "KS": (36.9, -102.1, 40.1, -94.5),
    ]

    /// States within `miles` of a point, by their boxes.
    public static func near(_ p: GeoPoint, miles: Double = 60) -> Set<String> {
        let dy = miles / 69, dx = miles / (69.17 * cos(p.lat * .pi / 180))
        return Set(boxes.filter { p.lat > $1.0 - dy && p.lat < $1.2 + dy && p.lon > $1.1 - dx && p.lon < $1.3 + dx }.keys)
    }
}
