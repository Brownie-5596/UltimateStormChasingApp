import Foundation
import ChaseKit
import MapCore

/// The parts of the chaseability score. Each hexagon has them as 0 (bad) to 100 (good); a part that isn't known is
/// left out of the score instead of counting as bad.
public enum ChasePart: String, CaseIterable, Identifiable, Sendable {
    case roads = "rd", grid = "gr", surface = "sf", maintenance = "mm", trees = "tr", terrain = "te", rivers = "rv", signal = "sg"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .roads: return "How many roads"
        case .grid: return "Square road grid"
        case .surface: return "Paved and gravel"
        case .maintenance: return "Few minimum maintenance roads"
        case .trees: return "Open, few trees"
        case .terrain: return "Flat ground"
        case .rivers: return "River crossings close by"
        case .signal: return "Cell signal (your logs)"
        }
    }

    public var defaultWeight: Double {
        switch self {
        case .roads: return 3
        case .grid, .surface, .trees: return 2
        case .maintenance, .terrain, .rivers, .signal: return 1
        }
    }

    public static let defaultWeights = Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.defaultWeight) })
}

/// The weighted score, computed the same way for the card (here) and for the map's colors (`expression`).
public struct ChaseScore: Sendable {
    /// Points added where you've driven before.
    public static let drivenBonus = 5
    /// However open the land is, a hexagon with almost no roads can't score more than its road part plus this.
    public static let roadCap = 30
    /// Most of the expression's per-hexagon tables; the newest hexagons are used.
    static let tableLimit = 3000

    public var weights: [ChasePart: Double]
    public var driven: Set<Int>
    /// Share of your signal checks that worked, by hexagon (0…100).
    public var signal: [Int: Int]

    public init(settings: PlacesSettings, driven: Set<Int> = [], signal: [Int: Int] = [:]) {
        weights = Dictionary(uniqueKeysWithValues: ChasePart.allCases.map { ($0, settings.weight($0)) })
        // A set too big for the style would make the map slow, so both the card and the colors use the same part of it.
        self.driven = driven.count > Self.tableLimit ? Set(driven.sorted().prefix(Self.tableLimit)) : driven
        self.signal = signal.count > Self.tableLimit
            ? Dictionary(uniqueKeysWithValues: signal.sorted { $0.key < $1.key }.prefix(Self.tableLimit).map { ($0.key, $0.value) }) : signal
    }

    /// Nil when nothing about the hexagon is known or every weight is 0.
    public func score(parts: [ChasePart: Double], hex: Int?) -> Int? {
        var p = parts
        if let hex, let s = signal[hex] { p[.signal] = Double(s) }
        var sum = 0.0, total = 0.0
        for (k, v) in p { sum += v * (weights[k] ?? 0); total += weights[k] ?? 0 }
        guard total > 0 else { return nil }
        var out = sum / total
        if let hex, driven.contains(hex) { out += Double(Self.drivenBonus) }
        if let r = p[.roads] { out = min(out, r + Double(Self.roadCap)) }
        return Int(min(100, max(0, out)).rounded())
    }

    /// The same score as a MapLibre expression over the hexagon's properties and id.
    public var expression: JSONValue {
        var num: [JSONValue] = ["+", 0], den: [JSONValue] = ["+", 0]
        for k in ChasePart.allCases where k != .signal {
            let w = weights[k] ?? 0
            guard w > 0 else { continue }
            num.append(["*", .num(w), ["coalesce", ["get", .string(k.rawValue)], 0]])
            den.append(["case", ["has", .string(k.rawValue)], .num(w), 0])
        }
        if let w = weights[.signal], w > 0, !signal.isEmpty {
            var value: [JSONValue] = ["match", ["id"]], known: [JSONValue] = ["match", ["id"]]
            for (id, v) in signal.sorted(by: { $0.key < $1.key }) {
                value += [.int(id), .num(Double(v) * w)]
            }
            known += [.array(signal.keys.sorted().map { .int($0) }), .num(w), 0]
            value.append(0)
            num.append(.array(value))
            den.append(.array(known))
        }
        var s: JSONValue = ["/", .array(num), ["max", .array(den), 0.001]]
        if !driven.isEmpty {
            s = ["+", s, ["match", ["id"], .array(driven.sorted().map { .int($0) }), .int(Self.drivenBonus), 0]]
        }
        return ["min", s, ["+", ["coalesce", ["get", "rd"], 100], .int(Self.roadCap)], 100]
    }

    public static let stops: [(score: Int, color: String, label: String)] = [
        (20, "#B2182B", "Bad"), (40, "#F4A582", "Poor"), (55, "#FEE08B", "Fair"), (70, "#92C5DE", "Good"), (85, "#2166AC", "Best"),
    ]

    public static func color(_ score: Int) -> String { stops.last { score >= $0.score }?.color ?? stops[0].color }

    public static func word(_ score: Int) -> String {
        switch score {
        case 80...: return "Great to chase in"
        case 65...: return "Good to chase in"
        case 50...: return "Fair"
        case 35...: return "Poor"
        default: return "Bad to chase in"
        }
    }
}
