import Foundation
import StormRadioCore
import MapCore

/// Holds the downloaded ahead indexes (one per state) and the current settings, shared by the roads map layers.
/// Thread-safe: the app loads files off the main thread and the map asks for alerts on it.
public final class RoadsAheadStore: @unchecked Sendable {
    public static let shared = RoadsAheadStore()

    private let lock = NSLock()
    private var indexes: [String: AheadIndex] = [:]
    private var _settings = RoadsSettings.defaults

    public init() {}

    public var settings: RoadsSettings {
        get { lock.lock(); defer { lock.unlock() }; return _settings }
        set { lock.lock(); _settings = newValue; lock.unlock() }
    }

    public var states: [String] { lock.lock(); defer { lock.unlock() }; return indexes.keys.sorted() }

    public func index(_ state: String) -> AheadIndex? { lock.lock(); defer { lock.unlock() }; return indexes[state] }

    public func set(_ index: AheadIndex?, for state: String) {
        lock.lock()
        indexes[state.uppercased()] = index
        lock.unlock()
    }

    /// Replaces everything with the files in `urls` (`roads-<st>-ahead.json`). Returns problems by file name.
    @discardableResult
    public func load(_ urls: [URL]) -> [String: String] {
        var fresh: [String: AheadIndex] = [:]
        var problems: [String: String] = [:]
        for url in urls {
            do {
                let idx = try AheadIndex(contentsOf: url)
                fresh[idx.state.isEmpty ? Self.state(fromName: url.lastPathComponent) : idx.state.uppercased()] = idx
            } catch {
                problems[url.lastPathComponent] = "\(error)"
            }
        }
        lock.lock()
        indexes = fresh
        lock.unlock()
        return problems
    }

    /// "roads-nd-ahead.json" → "ND".
    public static func state(fromName name: String) -> String {
        let parts = name.split(separator: "-")
        return parts.count >= 2 ? parts[1].uppercased() : name.uppercased()
    }

    public static func isAheadFile(_ name: String) -> Bool { name.hasPrefix("roads-") && name.hasSuffix("-ahead.json") }
    public static func isSurfaceFile(_ name: String) -> Bool { name.hasPrefix("roads-") && name.hasSuffix("-surface.json") }

    // MARK: Unpaved-roads lookups (surface detection)

    private var surfaces: [String: SurfaceIndex] = [:]

    public var surfaceStates: [String] { lock.lock(); defer { lock.unlock() }; return surfaces.keys.sorted() }

    /// Replaces the unpaved-roads lookups with the files in `urls` (`roads-<st>-surface.json`).
    @discardableResult
    public func loadSurfaces(_ urls: [URL]) -> [String: String] {
        var fresh: [String: SurfaceIndex] = [:]
        var problems: [String: String] = [:]
        for url in urls {
            do {
                let idx = try SurfaceIndex(contentsOf: url)
                fresh[idx.state.isEmpty ? Self.state(fromName: url.lastPathComponent) : idx.state.uppercased()] = idx
            } catch {
                problems[url.lastPathComponent] = "\(error)"
            }
        }
        lock.lock()
        surfaces = fresh
        lock.unlock()
        return problems
    }

    /// The lookup covering a point (nil: no file for where you are, so the iPad can't compare).
    public func surfaceIndex(at p: GeoPoint) -> SurfaceIndex? {
        lock.lock()
        let all = Array(surfaces.values)
        lock.unlock()
        return all.first { $0.covers(p) }
    }

    /// Everything ahead from every loaded state, as driving alerts, for the alert kinds in `kinds`.
    public func alerts(_ ctx: AheadContext, kinds: Set<RoadAlertKind>, layerID: String) -> [DrivingAlert] {
        let s = settings
        let wanted = kinds.filter { s.alert($0).on }
        guard !wanted.isEmpty else { return [] }
        let miles = wanted.map { s.alert($0).miles }.max() ?? 0
        guard miles > 0 else { return [] }
        lock.lock()
        let all = Array(indexes.values)
        lock.unlock()
        var out: [DrivingAlert] = []
        for idx in all {
            for hit in idx.ahead(ctx, miles: miles) {
                let k = hit.item.kind.alertKind
                guard wanted.contains(k), hit.miles <= s.alert(k).miles else { continue }
                if let a = RoadsWording.alert(hit.item, miles: hit.miles, speedMPH: ctx.speedMPH, settings: s, layerID: layerID) {
                    out.append(a)
                }
            }
        }
        // The nearest of each kind is enough.
        var seen = Set<RoadAlertKind>()
        return out.sorted { $0.miles < $1.miles }.filter { a in
            guard let k = RoadAlertKind(rawValue: a.id.components(separatedBy: "|").first ?? "") else { return true }
            return seen.insert(k).inserted
        }
    }
}

/// The words of the roads driving alerts (TTS-friendly: no abbreviations read as letters by accident).
public enum RoadsWording {
    public static func alert(_ item: AheadItem, miles: Double, speedMPH: Double, settings: RoadsSettings,
                             layerID: String = "") -> DrivingAlert? {
        let k = item.kind.alertKind
        let short = AheadOfMe.shortDistance(miles)
        let spokenDist = AheadOfMe.spokenDistance(miles)
        let road = item.text.map(spokenName)
        let at = road.map { ", at \($0)" } ?? ""
        let title: String, spoken: String
        var priority = 2
        let color: String
        switch item.kind {
        case .stop, .stopAssumed, .allWayStop, .yield, .uncontrolled, .tEnd:
            guard speedMPH >= settings.intersectionMinMPH else { return nil }
            priority = 3
            switch item.kind {
            case .stop:
                title = "Stop sign · \(short)"; spoken = "Stop sign \(spokenDist)\(at)"; color = "#FF3B30"
            case .stopAssumed:
                guard settings.assumedStops else { return nil }
                title = "Probable stop sign · \(short)"; spoken = "Probable stop sign \(spokenDist)\(at)"; color = "#FF9500"
            case .allWayStop:
                title = "All-way stop · \(short)"; spoken = "All way stop \(spokenDist)"; color = "#FF3B30"
            case .yield:
                title = "Yield sign · \(short)"; spoken = "Yield sign \(spokenDist)\(at)"; color = "#FF9500"
            case .tEnd:
                title = "Road ends at a T · \(short)"; spoken = "Road ends at a T intersection \(spokenDist)\(at)"; color = "#FF9500"
            default:
                let gravelOnly = !item.has(AheadItem.pavedApproach) && !item.has(AheadItem.pavedCross)
                if gravelOnly && !settings.uncontrolledOnGravel { return nil }
                title = "Uncontrolled intersection · \(short)"; spoken = "Uncontrolled intersection \(spokenDist)"; color = "#FFCC00"
            }
        case .pavementEnds:
            let next = item.nextClass ?? .gravel
            title = "Pavement ends · \(short)"
            spoken = "Pavement ends \(spokenDist), \(next.spoken) ahead"
            color = RoadClass.gravel.color
        case .minmaint:
            let next = item.nextClass ?? .minmaint
            title = (next == .trail ? "4WD trail ahead" : "Minimum maintenance road") + " · \(short)"
            spoken = (next == .trail ? "Four wheel drive trail" : "Minimum maintenance road") + " \(spokenDist)"
            color = next.color
        case .seasonal:
            title = "Seasonal road · \(short)"; spoken = "Seasonal road \(spokenDist), may not be maintained"; color = RoadClass.minmaint.color
        case .deadEndRoad:
            let len = Double(item.value) / 1609.344
            title = "Dead end road ahead · \(short)"
            spoken = "The road straight ahead is a dead end, \(spokenLength(len)) long"
            color = "#FF9500"
        case .deadEnd:
            title = "Dead end · \(short)"; spoken = "Dead end \(spokenDist)"; color = "#FF9500"
        case .gate:
            title = "Gate · \(short)"; spoken = "Gate across the road \(spokenDist)"; color = "#FF9500"
        case .rail:
            priority = 3
            let warn = ["no signs", "signs only", "flashing lights", "gates"][max(0, min(3, item.railWarning))]
            let busy = item.value >= settings.busyTrainsPerDay
            title = "Railroad crossing · \(short)" + (busy ? " · busy" : "")
            spoken = "Railroad crossing \(spokenDist), \(warn)" + (busy ? ", busy line" : "")
            color = item.railWarning >= 2 ? "#FF3B30" : "#FFCC00"
        case .closed:
            title = "Road closed · \(short)"; spoken = "Road closed \(spokenDist)"; color = "#FF3B30"; priority = 3
        case .wet:
            title = "Impassable when wet · \(short)"; spoken = "Road ahead is impassable when wet, \(spokenDist)"; color = "#A2845E"
        }
        return DrivingAlert(id: "\(k.rawValue)|\(item.key)", title: title, spoken: spoken, miles: miles,
                            systemImage: k.systemImage, color: color, priority: priority, layerID: layerID)
    }

    /// "13th Street (CR 17)" → "13th Street"; "ND 18" → "N D 18"; "CR 5" → "county road 5".
    public static func spokenName(_ name: String) -> String {
        var s = name
        if let open = s.firstIndex(of: "("), s.first != "(" {
            s = String(s[..<open]).trimmingCharacters(in: .whitespaces)
        }
        s = s.replacingOccurrences(of: "(", with: "").replacingOccurrences(of: ")", with: "")
        let words = s.split(separator: " ").map(String.init)
        let states: Set<String> = ["ND", "SD", "NE", "MN", "IA", "KS", "US", "MT", "WY", "CO", "MO", "WI", "SR"]
        let expanded = words.enumerated().map { i, w -> String in
            let nextIsNumber = i + 1 < words.count && words[i + 1].first?.isNumber == true
            if nextIsNumber && states.contains(w) { return w.map(String.init).joined(separator: " ") }
            if nextIsNumber && w == "I" { return "Interstate" }
            switch w {
            case "CR", "C.R.": return "county road"
            case "Rd": return "Road"
            case "St": return "Street"
            case "Ave": return "Avenue"
            case "Hwy": return "Highway"
            case "NE", "NW", "SE", "SW", "N", "S", "E", "W": return Compass.spoken(abbreviation: w) ?? w
            default: return w
            }
        }
        return expanded.joined(separator: " ")
    }

    static func spokenLength(_ miles: Double) -> String {
        if miles < 0.35 { return "a quarter mile" }
        if miles < 0.75 { return "half a mile" }
        if miles < 1.25 { return "1 mile" }
        let r = (miles * 2).rounded() / 2
        return r == r.rounded() ? "\(Int(r)) miles" : String(format: "%.1f miles", r)
    }
}
