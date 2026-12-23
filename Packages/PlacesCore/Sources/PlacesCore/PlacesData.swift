import Foundation
import ChaseKit
import StormRadioCore

/// One place from the downloaded files (`places-<st>-points.json`, written by data/pipelines/places/stations.py).
/// Optional fields are nil when nobody knows, and the app says so.
public struct PlaceItem: Codable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case gas, garage, carwash, covered, roof, sturdy, rest, storm

        /// Somewhere to put the truck under when it hails.
        public var isHailCover: Bool { [.gas, .garage, .carwash, .covered, .roof].contains(self) }
        /// Somewhere to go inside in a tornado.
        public var isSturdy: Bool { self == .sturdy || self == .storm }
    }

    public var k: String
    public var i: String
    public var o: Double
    public var a: Double
    public var w: String?
    public var n: String?
    public var t: String?
    public var z: String?
    public var b: String?
    public var h: String?
    public var hs: String?
    public var p: String?
    public var d: Int?
    public var cw: Int?
    public var cn: Int?
    public var cl: Double?
    public var ac: String?
    public var s: String?

    public init(kind: Kind, id: String, point: GeoPoint, what: String? = nil, name: String? = nil, town: String? = nil,
                zone: String? = nil, brand: String? = nil, hours: String? = nil, hoursSource: String? = nil, pay: String? = nil,
                diesel: Bool? = nil, canopyMapped: Bool = false, clearanceFeet: Double? = nil) {
        k = kind.rawValue; i = id; o = point.lon; a = point.lat; w = what; n = name; t = town; z = zone; b = brand; h = hours
        hs = hoursSource; p = pay; d = diesel.map { $0 ? 1 : 0 }; cn = canopyMapped ? 1 : nil; cl = clearanceFeet
    }

    public var id: String { i }
    /// Nil for a kind added by a newer data file.
    public var kind: Kind? { Kind(rawValue: k) }
    public var point: GeoPoint { GeoPoint(lat: a, lon: o) }
    public var title: String { n ?? b ?? w ?? "Place" }
    public var what: String { w ?? "Place" }
    public var diesel: Bool? { d.map { $0 == 1 } }
    public var clearanceFeet: Double? { cl }
    public var timeZone: TimeZone { TimeZone(identifier: z ?? "America/Chicago") ?? TimeZone(identifier: "America/Chicago")! }
    /// "Cenex in Towner"
    public var titleAndTown: String { t.map { "\(title) in \($0)" } ?? title }

    /// Nil = hours unknown (none listed, or in a form the app can't read).
    public func openState(at date: Date) -> OpeningHours.State? {
        h.flatMap(OpeningHours.init)?.state(at: date, timeZone: timeZone)
    }
}

/// A downloaded points file.
public struct PlacesFile: Codable, Sendable {
    public static let formatName = "ultimate-chase-places"
    public var format: String
    public var version: Int
    public var state: String
    public var dataVersion: String
    public var items: [PlaceItem]

    public enum ReadError: Error, Equatable { case wrongFormat, newerVersion(Int) }

    public init(state: String, dataVersion: String, items: [PlaceItem]) {
        format = Self.formatName; version = 1; self.state = state; self.dataVersion = dataVersion; self.items = items
    }

    public static func read(_ data: Data) throws -> PlacesFile {
        let f = try JSONDecoder().decode(PlacesFile.self, from: data)
        guard f.format == formatName else { throw ReadError.wrongFormat }
        guard f.version <= 1 else { throw ReadError.newerVersion(f.version) }
        return f
    }
}

/// The viewpoints of one state as a list (`places-<st>-views.json`), for "nearby".
public struct ViewSpotsFile: Codable, Sendable {
    public var format: String
    public var version: Int
    public var state: String
    public var dataVersion: String
    public var lat: [Double]
    public var lon: [Double]
    public var road: [String]
    public var sf: [String]
    public var rise: [Int]
    public var view: [[Int]]

    public var spots: [ViewSpot] {
        let n = [lat.count, lon.count, road.count, rise.count, view.count, sf.count].min() ?? 0
        return (0..<n).filter { view[$0].count == 16 }.map {
            ViewSpot(point: GeoPoint(lat: lat[$0], lon: lon[$0]), road: road[$0], surface: sf[$0], riseFeet: rise[$0], miles: view[$0])
        }
    }

    public static func read(_ data: Data) throws -> ViewSpotsFile {
        let f = try JSONDecoder().decode(ViewSpotsFile.self, from: data)
        guard f.format == "ultimate-chase-views" else { throw PlacesFile.ReadError.wrongFormat }
        guard f.version <= 1 else { throw PlacesFile.ReadError.newerVersion(f.version) }
        return f
    }
}

/// A hilltop or rise on a road, with how far you can see (miles, 0…25) in 16 directions: N, NNE, NE …
public struct ViewSpot: Hashable, Identifiable, Sendable {
    public var point: GeoPoint
    public var road: String
    public var surface: String
    public var riseFeet: Int
    public var miles: [Int]
    public var id: String { String(format: "%.5f,%.5f", point.lat, point.lon) }

    public init(point: GeoPoint, road: String, surface: String, riseFeet: Int, miles: [Int]) {
        self.point = point; self.road = road; self.surface = surface; self.riseFeet = riseFeet; self.miles = miles
    }

    public static let directions = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]

    /// The view toward one of the eight compass directions: the middle of it and the two beside it, averaged, so a
    /// slot between trees isn't called a great view.
    public static func toward(_ index16: Int, _ miles: [Int]) -> Int {
        guard miles.count == 16 else { return 0 }
        let k = ((index16 % 16) + 16) % 16
        return Int((Double(miles[(k + 15) % 16] + 2 * miles[k] + miles[(k + 1) % 16]) / 4).rounded())
    }

    public static func grade(_ miles: Int) -> String {
        switch miles {
        case 15...: return "Great view"
        case 8...: return "Good view"
        case 4...: return "Fair view"
        case 1...: return "Short view"
        default: return "Blocked"
        }
    }
}
