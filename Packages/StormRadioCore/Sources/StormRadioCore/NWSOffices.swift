import Foundation

/// An NWS Weather Forecast Office.
public struct NWSOffice: Hashable, Sendable, Identifiable {
    /// Three-letter office id, e.g. "OUN".
    public var id: String
    /// Four-letter id used by the NWS API, e.g. "KOUN" (Alaska/Hawaii/territories differ: "PAFC", "PHFO", "TJSJ").
    public var icao: String
    /// "Norman"
    public var city: String
    /// "OK"
    public var state: String
    /// Middle of the office's forecast area.
    public var point: GeoPoint

    public var name: String { "\(city), \(state)" }
    /// The office's home page, e.g. https://www.weather.gov/oun
    public var homePage: URL { URL(string: "https://www.weather.gov/\(id.lowercased())")! }
}

/// The NWS offices (offline table), and which ones cover the area around you.
public enum NWSOffices {
    public static let all: [NWSOffice] = rawData.split(separator: "\n").compactMap { line in
        let f = line.split(separator: "|", omittingEmptySubsequences: false)
        guard f.count == 6, let lat = Double(f[4]), let lon = Double(f[5]) else { return nil }
        return NWSOffice(id: String(f[0]), icao: String(f[1]), city: String(f[2]), state: String(f[3]), point: GeoPoint(lat: lat, lon: lon))
    }

    static let byID: [String: NWSOffice] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Accepts "OUN", "oun" or "KOUN".
    public static func office(_ id: String) -> NWSOffice? {
        let u = id.uppercased().trimmingCharacters(in: .whitespaces)
        if let o = byID[u] { return o }
        if u.count == 4 { return byID[String(u.dropFirst())] ?? all.first { $0.icao == u } }
        return nil
    }

    /// API id for an office ("OUN" -> "KOUN").
    public static func icao(_ id: String) -> String {
        office(id)?.icao ?? (id.count == 3 ? "K" + id.uppercased() : id.uppercased())
    }

    /// Three-letter id from an API office id ("KOUN" -> "OUN").
    public static func shortID(_ id: String) -> String {
        office(id)?.id ?? (id.count == 4 ? String(id.dropFirst()) : id)
    }

    /// Offices responsible for the counties within `miles` of a point, closest first.
    public static func covering(_ p: GeoPoint, miles: Double) -> [String] {
        var out: [String] = []
        for item in CountyDirectory.within(miles: miles, of: p) {
            for o in item.county.offices where !out.contains(o) { out.append(o) }
        }
        if out.isEmpty, let c = CountyDirectory.nearest(to: p) { out = c.offices }
        return out
    }
}
