import Foundation
import ChaseKit

/// Spec 09's settings (stored in chase settings under "places"; merged onto these defaults when read).
public struct PlacesSettings: ModuleSettings {
    public static let moduleID = PlacesInfo.moduleID
    public static let defaults = PlacesSettings()

    /// How tall the truck is, with anything on the roof (inches).
    public var truckHeightInches: Double
    // Filters. Places where the answer isn't known stay on the map, drawn gray.
    /// Hide places known to be closed right now.
    public var hideClosed: Bool
    /// Hide cover known to be too low for the truck.
    public var hideTooLow: Bool
    public var only24h: Bool
    public var onlyDiesel: Bool
    /// Only stations where you can probably pay at the pump (big chains and your own marks).
    public var onlyPayAtPump: Bool
    /// `PlaceItem.Kind` raw values switched off on the hail cover layer.
    public var hiddenCover: [String]

    // Last gas.
    public var lastGasOn: Bool
    /// Warn when the next gas ahead is farther than this.
    public var lastGasMiles: Double
    /// How far a full tank goes. 0 = don't use it.
    public var tankRangeMiles: Double

    // Viewpoints.
    /// Direction to look toward: 0 = N, 2 = NE … 14 = NW; -1 = any.
    public var viewDirection: Int
    public var viewMinMiles: Int

    /// Chaseability weights by part (`ChasePart` raw value).
    public var weights: [String: Double]

    public init(truckHeightInches: Double = 78, hideClosed: Bool = false, hideTooLow: Bool = false, only24h: Bool = false,
                onlyDiesel: Bool = false, onlyPayAtPump: Bool = false, hiddenCover: [String] = [], lastGasOn: Bool = true,
                lastGasMiles: Double = 40, tankRangeMiles: Double = 0, viewDirection: Int = -1, viewMinMiles: Int = 8,
                weights: [String: Double] = ChasePart.defaultWeights) {
        self.truckHeightInches = truckHeightInches
        self.hideClosed = hideClosed
        self.hideTooLow = hideTooLow
        self.only24h = only24h
        self.onlyDiesel = onlyDiesel
        self.onlyPayAtPump = onlyPayAtPump
        self.hiddenCover = hiddenCover
        self.lastGasOn = lastGasOn
        self.lastGasMiles = lastGasMiles
        self.tankRangeMiles = tankRangeMiles
        self.viewDirection = viewDirection
        self.viewMinMiles = viewMinMiles
        self.weights = weights
    }

    public func weight(_ p: ChasePart) -> Double { max(0, weights[p.rawValue] ?? p.defaultWeight) }

    /// "6 ft 6 in"
    public static func heightText(inches: Double) -> String {
        let i = Int(inches.rounded())
        return i % 12 == 0 ? "\(i / 12) ft" : "\(i / 12) ft \(i % 12) in"
    }

    public static func heightText(feet: Double) -> String { heightText(inches: feet * 12) }
}

/// Does the truck fit?
public enum Clearance: Hashable, Sendable {
    case fits(feet: Double)
    /// It fits by less than 3 inches.
    case tight(feet: Double)
    case tooLow(feet: Double)
    case unknown

    public static func check(_ feet: Double?, truckInches: Double) -> Clearance {
        guard let feet else { return .unknown }
        let spare = feet * 12 - truckInches
        // Clearances are stored to a tenth of a foot (about an inch), so an exact match counts as tight, not as fitting.
        return spare < 0 ? .tooLow(feet: feet) : spare < 3 ? .tight(feet: feet) : .fits(feet: feet)
    }

    public func text(truckInches: Double) -> String {
        let truck = PlacesSettings.heightText(inches: truckInches)
        switch self {
        case .fits(let f): return "\(PlacesSettings.heightText(feet: f)): your truck fits (\(truck))"
        case .tight(let f): return "\(PlacesSettings.heightText(feet: f)): very tight for your truck (\(truck))"
        case .tooLow(let f): return "\(PlacesSettings.heightText(feet: f)): TOO LOW for your truck (\(truck))"
        case .unknown: return "Unknown. Check the sign before you drive in."
        }
    }
}
