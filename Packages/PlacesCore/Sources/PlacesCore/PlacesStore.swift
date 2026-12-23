import Foundation
import ChaseKit
import StormRadioCore
import MapCore

/// Everything read from the downloaded places files, plus your marks and settings, shared by the layers and screens.
/// Thread-safe: files load off the main thread.
public final class PlacesStore: @unchecked Sendable {
    public static let shared = PlacesStore(mine: MyPlacesStore(url: MyPlacesStore.defaultFolder()?.appendingPathComponent("mine.json")))

    public let mine: MyPlacesStore
    private let lock = NSLock()
    private var _items: [PlaceItem] = []
    private var _byID: [String: PlaceItem] = [:]
    private var _spots: [ViewSpot] = []
    private var _graph: FuelGraph?
    private var _versions: [String: String] = [:]
    private var _settings = PlacesSettings.defaults

    public init(mine: MyPlacesStore) { self.mine = mine }

    private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }

    public var settings: PlacesSettings {
        get { locked { _settings } }
        set { locked { _settings = newValue } }
    }
    public var items: [PlaceItem] { locked { _items } }
    public var spots: [ViewSpot] { locked { _spots } }
    public var graph: FuelGraph? { locked { _graph } }
    /// State → date of the data.
    public var versions: [String: String] { locked { _versions } }
    public func item(_ id: String) -> PlaceItem? { locked { _byID[id] } }

    public static func isPointsFile(_ n: String) -> Bool { n.hasPrefix("places-") && n.hasSuffix("-points.json") }
    public static func isGraphFile(_ n: String) -> Bool { n.hasPrefix("places-") && n.hasSuffix("-fuelgraph.json") }
    public static func isViewsFile(_ n: String) -> Bool { n.hasPrefix("places-") && n.hasSuffix("-views.json") }

    /// Replaces everything with the files in `urls`. Returns problems by file name.
    @discardableResult
    public func load(_ urls: [URL]) -> [String: String] {
        var items: [PlaceItem] = [], spots: [ViewSpot] = [], graphs: [FuelGraphFile] = []
        var versions: [String: String] = [:], problems: [String: String] = [:]
        for url in urls {
            let name = url.lastPathComponent
            do {
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                if Self.isPointsFile(name) {
                    let f = try PlacesFile.read(data)
                    items += f.items.filter { $0.kind != nil }
                    versions[f.state] = f.dataVersion
                } else if Self.isGraphFile(name) {
                    graphs.append(try FuelGraphFile.read(data))
                } else if Self.isViewsFile(name) {
                    spots += try ViewSpotsFile.read(data).spots
                }
            } catch {
                problems[name] = "\(error)"
            }
        }
        // A station on the state line can be in both states' files.
        var byID: [String: PlaceItem] = [:]
        items = items.filter { byID.updateValue($0, forKey: $0.id) == nil }
        let graph = graphs.isEmpty ? nil : FuelGraph(graphs.sorted { $0.state < $1.state })
        locked { _items = items; _byID = byID; _spots = spots; _graph = graph; _versions = versions }
        return problems
    }

    // MARK: Filters

    /// Does the place pass the filters? Only what's known to fail is hidden, except "24 hours", "diesel" and "pay at
    /// pump", which ask for a yes.
    public func shows(_ p: PlaceItem, now: Date, settings s: PlacesSettings? = nil) -> Bool {
        let s = s ?? settings
        let mark = mine.mark(p.id)
        if s.hideClosed {
            if mark?.tags.contains(.closed) == true { return false }
            if let st = p.openState(at: now), !st.isOpen { return false }
        }
        if p.kind == .gas {
            if s.only24h, !(p.h.flatMap(OpeningHours.init)?.always ?? false) { return false }
            if s.onlyDiesel, p.diesel != true { return false }
            if s.onlyPayAtPump, !PayAtPump.of(p, mark: mark).probably { return false }
        }
        return true
    }

    public func showsAsCover(_ p: PlaceItem, now: Date, settings s: PlacesSettings? = nil) -> Bool {
        let s = s ?? settings
        guard let kind = p.kind, kind.isHailCover, !s.hiddenCover.contains(kind.rawValue) else { return false }
        if mine.mark(p.id)?.tags.contains(.closed) == true { return false }
        if s.hideTooLow, case .tooLow = Clearance.check(p.clearanceFeet, truckInches: s.truckHeightInches) { return false }
        // A closed gas station's canopy is still a canopy; a closed car wash or garage is a shut door.
        if s.hideClosed, kind != .gas, kind != .roof, let st = p.openState(at: now), !st.isOpen { return false }
        return true
    }

    // MARK: Nearby

    public struct Near: Identifiable, Sendable {
        public var item: PlaceItem
        public var miles: Double
        public var bearing: Double
        public var id: String { item.id }
    }

    /// The closest places that pass `keep`, in a straight line.
    public func nearest(to p: GeoPoint, count: Int, within miles: Double = 100, where keep: (PlaceItem) -> Bool) -> [Near] {
        let dLat = miles / 69, dLon = miles / 44
        return items.lazy.filter { abs($0.a - p.lat) <= dLat && abs($0.o - p.lon) <= dLon }.filter(keep)
            .map { Near(item: $0, miles: Geo.distanceMiles(p, $0.point), bearing: Geo.bearing(from: p, to: $0.point)) }
            .filter { $0.miles <= miles }.sorted { $0.miles < $1.miles }.prefix(count).map { $0 }
    }

    // MARK: Last gas

    private var pending: (alert: DrivingAlert, at: GeoPoint, heading: Double, time: Date)?
    private var checked: (at: GeoPoint, heading: Double, time: Date)?
    private var checking = false
    private var said: [String: Date] = [:]
    private let queue = DispatchQueue(label: "places.lastgas", qos: .utility)

    /// The warning for right now, computed on the spot.
    public func lastGas(_ ctx: AheadContext, milesSinceFill: Double? = nil) -> DrivingAlert? {
        let s = settings
        guard s.lastGasOn, let ahead = graph?.ahead(from: ctx.position, heading: ctx.heading) else { return nil }
        let left = s.tankRangeMiles > 0 ? milesSinceFill.map { max(0, s.tankRangeMiles - $0) } : nil
        guard let w = LastGas.evaluate(ahead, station: { self.item($0) }, mark: { self.mine.mark($0) }, speedMPH: ctx.speedMPH, now: ctx.time,
                                       threshold: s.lastGasMiles, rangeLeft: left) else { return nil }
        let near = nearest(to: ctx.position, count: 1) { p in
            p.kind == .gas && LastGas.usable(p, mark: self.mine.mark(p.id), miles: 0, speedMPH: ctx.speedMPH, now: ctx.time)
        }.first
        return LastGas.alert(w, nearest: near.map { ($0.item, $0.miles, $0.bearing) }, now: ctx.time)
    }

    /// For the driving alerts, which must answer right away: starts a check in the background every mile or so (or
    /// after a turn), and hands over the newest answer while it still applies. Each warning is given once in 2 hours.
    public func lastGasAlerts(_ ctx: AheadContext, milesSinceFill: @escaping @Sendable () -> Double?) -> [DrivingAlert] {
        lock.lock()
        defer { lock.unlock() }
        said = said.filter { ctx.time.timeIntervalSince($0.value) < 7200 }
        let due = checked.map { c in
            Geo.distanceMiles(c.at, ctx.position) >= 1 || FuelGraph.turn(c.heading, ctx.heading) > 40 || ctx.time.timeIntervalSince(c.time) > 120
        } ?? true
        if due, !checking {
            checking = true
            checked = (ctx.position, ctx.heading, ctx.time)
            queue.async { [weak self] in
                guard let self else { return }
                let found = self.lastGas(ctx, milesSinceFill: milesSinceFill())
                self.locked {
                    self.pending = found.map { ($0, ctx.position, ctx.heading, ctx.time) }
                    self.checking = false
                }
            }
        }
        guard let p = pending, said[p.alert.id] == nil, ctx.time.timeIntervalSince(p.time) < 60,
              FuelGraph.turn(p.heading, ctx.heading) <= 40 else { return [] }
        said[p.alert.id] = ctx.time
        pending = nil
        return [p.alert]
    }

    /// For tests: waits for a running check.
    func waitForCheck() { queue.sync {} }
}

/// Can you pay at the pump? Your mark first, then the map, then "probably" for big chains.
public enum PayAtPump: Hashable, Sendable {
    case yours, mapped, likely, insideOnly, unknown

    public static func of(_ p: PlaceItem, mark: StationMark?) -> PayAtPump {
        if mark?.tags.contains(.payAtPump) == true { return .yours }
        if mark?.tags.contains(.insideOnly) == true { return .insideOnly }
        switch p.p {
        case "yes": return .mapped
        case "likely": return .likely
        default: return .unknown
        }
    }

    public var probably: Bool { self == .yours || self == .mapped || self == .likely }

    public var text: String {
        switch self {
        case .yours: return "Yes (your mark)"
        case .mapped: return "Yes (OpenStreetMap)"
        case .likely: return "Likely (big chain, not checked)"
        case .insideOnly: return "No, pay inside (your mark)"
        case .unknown: return "Unknown"
        }
    }
}
