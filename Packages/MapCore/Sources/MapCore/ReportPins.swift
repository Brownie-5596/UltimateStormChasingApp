import Foundation
import ChaseKit
import StormRadioCore

/// How a storm report looks on the map: a color for what it is, and the amount in a few characters under the pin.
public extension StormReport {
    /// From the National Weather Service (its reports are checked), not straight from a spotter or a phone app.
    var isOfficial: Bool { source == .nwsLSR }

    /// "5.4\"", "45 mph", "0.25 mi vis", "T" (trace). Nil when the report has no amount.
    var pinAmount: String? {
        guard let m = magnitude else { return nil }
        if let w = windMph { return "\(Int(w.rounded())) mph" }
        if isTrace { return "T" }
        if isVisibility { return "\(Self.number(m)) mi vis" }
        switch category {
        case .hail, .snow, .heavyRain: return "\(Self.number(m))\""
        default: return nil
        }
    }
}

public enum ReportPinColor {
    public static let snow = "#1E6FFF", ice = "#FF3FA4", sleet = "#B06BFF", blizzard = "#6A2BE0"
    public static let wind = "#C98A00", windDamage = "#8B5A2B"

    /// Winter reports are split up: snow, ice, sleet and blizzard conditions each have their own color.
    public static func color(_ r: StormReport) -> String {
        switch r.category {
        case .snow:
            let t = r.typeText.lowercased()
            if t.contains("blizzard") || t.contains("blowing") { return blizzard }
            if t.contains("sleet") { return sleet }
            if t.contains("ice") || t.contains("freez") { return ice }
            return snow
        case .windGust: return wind
        case .windDamage: return windDamage
        default: return MapColors.report(r.category)
        }
    }
}

/// The reports drawn right now, so a tapped pin can show its card. Safe from any thread.
public final class MapReportStore: @unchecked Sendable {
    public static let shared = MapReportStore()
    private let lock = NSLock()
    private var byID: [String: StormReport] = [:]

    public init() {}

    public func set(_ reports: [StormReport]) {
        let new = Dictionary(reports.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        lock.lock()
        byID = new
        lock.unlock()
    }

    public func report(_ id: String) -> StormReport? {
        lock.lock()
        defer { lock.unlock() }
        return byID[id]
    }

    /// The radio's reports and the map's own download as one list, newest first, each report once.
    public static func merged(_ lists: [StormReport]..., hours: Double, now: Date = Date()) -> [StormReport] {
        var seen = Set<String>()
        return lists.joined()
            .filter { now.timeIntervalSince($0.eventTime) <= hours * 3600 && seen.insert($0.id).inserted }
            .sorted { $0.eventTime > $1.eventTime }
    }
}

/// The order of a tap's cards: reports first, things nearby next, spotters and county names last.
public enum MapTapOrder {
    public static func isReport(_ card: MapDetailCard) -> Bool {
        card.layerID == MapEngineInfo.reports || card.layerID == "local.reports"
    }

    static func rank(_ layerID: String) -> Int {
        switch layerID {
        case MapEngineInfo.reports: return 0
        case "local.reports": return 1
        case MapEngineInfo.mds: return 2
        case MapEngineInfo.chasers: return 80
        case MapEngineInfo.area: return 85
        case MapEngineInfo.counties, MapEngineInfo.cwa, MapEngineInfo.states, MapEngineInfo.country: return 90
        default: return 10
        }
    }

    public static func sorted(_ cards: [MapDetailCard]) -> [MapDetailCard] {
        cards.enumerated().sorted { a, b in
            let ra = rank(a.element.layerID), rb = rank(b.element.layerID)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }
}
