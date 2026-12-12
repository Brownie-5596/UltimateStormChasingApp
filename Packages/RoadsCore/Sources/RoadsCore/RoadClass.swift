import Foundation

/// What a road is made of, as the roads layer colors it.
public enum RoadClass: String, Codable, CaseIterable, Sendable, Identifiable {
    case paved, gravel, dirt, trail, minmaint, unknown

    public var id: String { rawValue }

    /// Index in the pipeline's class list (`classify.CLASSES`), used by the ahead index.
    public static let pipelineOrder: [RoadClass] = [.paved, .gravel, .dirt, .trail, .minmaint, .unknown]

    public var title: String {
        switch self {
        case .paved: return "Paved"
        case .gravel: return "Gravel"
        case .dirt: return "Dirt (graded or unimproved)"
        case .trail: return "4WD trail"
        case .minmaint: return "Minimum maintenance"
        case .unknown: return "Unknown surface"
        }
    }

    /// Short words for speech and banners ("gravel").
    public var spoken: String {
        switch self {
        case .paved: return "pavement"
        case .gravel: return "gravel"
        case .dirt: return "dirt"
        case .trail: return "four wheel drive trail"
        case .minmaint: return "minimum maintenance road"
        case .unknown: return "unknown surface"
        }
    }

    /// "#RRGGBB" on the map and in the legend.
    public var color: String {
        switch self {
        case .paved: return "#E5E5EA"
        case .gravel: return "#FF9F0A"
        case .dirt: return "#A2845E"
        case .trail: return "#FF453A"
        case .minmaint: return "#BF5AF2"
        case .unknown: return "#8E8E93"
        }
    }

    public var isUnpaved: Bool { self != .paved && self != .unknown }
    public var isRough: Bool { self == .trail || self == .minmaint }
    /// Drawn dashed (the worst roads).
    public var dashed: Bool { isRough }
}

/// The speed you may drive where none is posted.
public enum SpeedDefaults {
    public struct Rule: Hashable, Sendable {
        public var paved: Int
        public var unpaved: Int
        public var law: String
    }

    /// Looked up for ND and NE (docs/research/03-map-roads.md); other states aren't checked yet.
    public static let rules: [String: Rule] = [
        "ND": Rule(paved: 55, unpaved: 55, law: "N D C C 39-09-02"),
        "NE": Rule(paved: 55, unpaved: 50, law: "Nebraska statute 60-6,186"),
    ]

    public static func mph(state: String, surface: RoadClass) -> Int? {
        guard let r = rules[state.uppercased()] else { return nil }
        if surface == .paved { return r.paved }
        return surface.isUnpaved ? r.unpaved : nil
    }

    /// The card's speed line: "55 mph (posted, OpenStreetMap)" or "Unknown — state default applies: 50 mph".
    public static func text(posted: Int?, postedSource: String?, stateDefault: Int?, law: String?) -> String {
        if let posted { return "\(posted) mph posted" + (postedSource.map { " (\($0))" } ?? "") }
        if let stateDefault { return "Unknown — state default applies: \(stateDefault) mph" + (law.map { " (\($0))" } ?? "") }
        return "Unknown — state default applies (check the state's law)"
    }
}
