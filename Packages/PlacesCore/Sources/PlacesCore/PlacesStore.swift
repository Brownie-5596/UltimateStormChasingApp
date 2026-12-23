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

    /// A stretch without gas that a warning was given for.
    struct Stretch {
        var id: String
        var range: Bool
        /// Where on the odometer the next gas (or the end of what's known) is.
        var target: Double
        var since: Date
    }

    /// A check's answer, in odometer miles so answers from different places can be compared.
    struct Claim {
        var range: Bool
        /// Where the next gas, or the end of what's known, is.
        var target: Double
        /// The next gas is known, not just "at least".
        var sure: Bool

        init(_ w: LastGas.Warning, odometer: Double) {
            switch w {
            case .last(_, let miles, let g, let atLeast): target = odometer + miles + g; range = false; sure = !atLeast
            case .none(let g, let atLeast, _): target = odometer + g; range = false; sure = !atLeast
            case .range(let next, let g, _): target = odometer + g; range = true; sure = next != nil
            }
        }

        func agrees(with c: Claim) -> Bool { range == c.range && sure == c.sure && (!sure || abs(target - c.target) <= 3) }
    }

    /// One check: the warning, if any, and the miles since the fill-up when the tank range says it may be empty.
    struct Check { var warning: LastGas.Warning?; var nearest: LastGas.Nearest?; var emptyAt: Double? }

    struct GapState {
        var odometer = 0.0
        var last: GeoPoint?
        var checked: (at: GeoPoint, heading: Double, time: Date)?
        var checking = false
        /// What the last check found. Nothing is said, changed or taken back before two checks in a row agree: a turn in
        /// a town can look like leaving it.
        var candidate: Claim?
        /// The miles since the fill-up when "you may be out of gas" was said. It isn't said again until you fill up.
        var saidEmptyAt: Double?
        var offer: DrivingAlert?
        var stretch: Stretch?
        var count = 0
    }

    private var gap = GapState()
    private let queue = DispatchQueue(label: "places.lastgas", qos: .utility)
    /// A warning is offered this long. The driving alerts say it once the radio is quiet, and don't repeat it within 15
    /// minutes, so this has to stay under that.
    static let offerFor: TimeInterval = 14 * 60
    /// The fuel warning comes back after this long.
    static let rangeAgain: TimeInterval = 40 * 60

    /// `saidEmptyAt`: see `GapState`.
    private func check(_ ctx: AheadContext, milesSinceFill: Double?, saidEmptyAt: Double? = nil) -> Check {
        let s = settings
        guard s.lastGasOn, let ahead = graph?.ahead(from: ctx.position, heading: ctx.heading) else { return Check() }
        var left = s.tankRangeMiles > 0 ? milesSinceFill.map { max(0, s.tankRangeMiles - $0) } : nil
        let empty = left.map { $0 < 1 } ?? false
        // It was said, and nothing has changed since.
        if empty, let said = saidEmptyAt, let m = milesSinceFill, m >= said { left = nil }
        guard let w = LastGas.evaluate(ahead, station: { self.item($0) }, mark: { self.mine.mark($0) }, speedMPH: ctx.speedMPH, now: ctx.time,
                                       threshold: s.lastGasMiles, rangeLeft: left) else { return Check() }
        let near = LastGas.nearest(ahead) { id, miles in
            guard let p = self.item(id), LastGas.usable(p, mark: self.mine.mark(id), miles: miles, speedMPH: ctx.speedMPH, now: ctx.time) else { return nil }
            return p
        }
        return Check(warning: w, nearest: near, emptyAt: empty && left != nil ? milesSinceFill : nil)
    }

    /// The warning for right now, computed on the spot.
    public func lastGas(_ ctx: AheadContext, milesSinceFill: Double? = nil) -> DrivingAlert? {
        let c = check(ctx, milesSinceFill: milesSinceFill)
        return c.warning.map { LastGas.alert($0, nearest: c.nearest, now: ctx.time) }
    }

    /// For the driving alerts, which must answer right away: starts a check in the background every half mile (or after a
    /// turn) and hands over the newest answer for as long as it applies, so one that had to wait for the radio still gets
    /// said. A stretch without gas keeps one id from "last gas" to the next station.
    public func lastGasAlerts(_ ctx: AheadContext, milesSinceFill: @escaping @Sendable () -> Double?) -> [DrivingAlert] {
        lock.lock()
        defer { lock.unlock() }
        if let l = gap.last { gap.odometer += Geo.distanceMiles(l, ctx.position) }
        gap.last = ctx.position
        let turned = gap.checked.map { FuelGraph.turn($0.heading, ctx.heading) > 40 } ?? false
        if turned { gap.offer = nil }
        let due = gap.checked.map { c in
            turned || Geo.distanceMiles(c.at, ctx.position) >= 0.5 || ctx.time.timeIntervalSince(c.time) > 120
        } ?? true
        if due, !gap.checking {
            gap.checking = true
            gap.checked = (ctx.position, ctx.heading, ctx.time)
            let odometer = gap.odometer
            // While that warning is still waiting to be said, it stays.
            let said = gap.offer != nil && gap.stretch?.range == true ? nil : gap.saidEmptyAt
            queue.async { [weak self] in
                guard let self else { return }
                let found = self.check(ctx, milesSinceFill: milesSinceFill(), saidEmptyAt: said)
                self.locked {
                    self.gap.settle(found, odometer: odometer, now: ctx.time)
                    self.gap.checking = false
                }
            }
        }
        if let c = gap.checked, ctx.time.timeIntervalSince(c.time) > 180 { return [] }
        return gap.offer.map { [$0] } ?? []
    }

    /// For tests: a new drive.
    func forgetDrive() { waitForCheck(); locked { gap = GapState() } }

    /// For tests: waits for a running check.
    func waitForCheck() { queue.sync {} }
}

extension PlacesStore.GapState {
    /// Decides whether a finished check is worth saying: not when it's the stretch already warned about.
    mutating func settle(_ found: PlacesStore.Check, odometer: Double, now: Date) {
        let before = candidate
        guard let w = found.warning else {
            candidate = nil
            if before == nil { offer = nil }          // the second time in a row
            return
        }
        let claim = PlacesStore.Claim(w, odometer: odometer)
        candidate = claim
        guard let before, before.agrees(with: claim) else { return }
        // The same stretch: its next gas isn't reached yet, and it hasn't turned out much farther than was said. A fuel
        // warning is a new thing even in a stretch that was already announced.
        let same = stretch.map { s in
            odometer < s.target && (!claim.sure || claim.target <= s.target + 10) && (!claim.range || s.range)
        } ?? false
        if same, let s = stretch {
            let age = now.timeIntervalSince(s.since)
            if claim.range, found.emptyAt == nil, age > PlacesStore.rangeAgain {
                stretch?.since = now
            } else if age > PlacesStore.offerFor {
                offer = nil
                return
            }
        } else {
            count += 1
            stretch = PlacesStore.Stretch(id: "places.gas.\(claim.range ? "range" : "gap")|\(count)", range: claim.range, target: claim.target, since: now)
        }
        if let e = found.emptyAt { saidEmptyAt = e }
        offer = LastGas.alert(w, nearest: found.nearest, id: stretch?.id, now: now)
    }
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
