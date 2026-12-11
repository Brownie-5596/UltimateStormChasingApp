import Foundation
import ChaseKit
import StormRadioCore

/// One connection check along the route (spec 10 draws the map layer from these).
///
/// iOS gives apps no signal strength. What's logged: whether data worked, how long a tiny request took, the network
/// path (Wi-Fi / cellular, "expensive" = cellular or a Personal Hotspot), and on the iPhone the radio technology
/// (LTE / 5G). The iPad on the phone's hotspot can't see the phone's radio, so run the logger on the iPhone too and
/// merge the files.
public struct SignalSample: Codable, Hashable, Sendable {
    public var time: Date
    public var lat: Double?
    public var lon: Double?
    /// "iPad", "iPhone".
    public var device: String
    /// "wifi", "cellular", "wired", "other", "none".
    public var interface: String
    /// iOS thinks the connection is cellular or a Personal Hotspot.
    public var expensive: Bool
    /// Low Data Mode.
    public var constrained: Bool
    /// "LTE", "5G", "5G NSA", "3G"… (iPhone only).
    public var radio: String?
    public var dataWorked: Bool
    /// Round trip of the tiny test request, milliseconds.
    public var latencyMs: Int?

    public init(time: Date, lat: Double? = nil, lon: Double? = nil, device: String, interface: String, expensive: Bool = false,
                constrained: Bool = false, radio: String? = nil, dataWorked: Bool, latencyMs: Int? = nil) {
        self.time = time
        self.lat = lat
        self.lon = lon
        self.device = device
        self.interface = interface
        self.expensive = expensive
        self.constrained = constrained
        self.radio = radio
        self.dataWorked = dataWorked
        self.latencyMs = latencyMs
    }

    public var point: GeoPoint? { lat.flatMap { la in lon.map { GeoPoint(lat: la, lon: $0) } } }
}

public enum SignalLog {
    /// Short names for `CTRadioAccessTechnology…` values (compare against the constants' raw strings).
    public static func radioName(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        let t = raw.replacingOccurrences(of: "CTRadioAccessTechnology", with: "")
        switch t {
        case "NR": return "5G"
        case "NRNSA": return "5G NSA"
        case "LTE": return "LTE"
        case "WCDMA", "HSDPA", "HSUPA", "eHRPD", "CDMAEVDORev0", "CDMAEVDORevA", "CDMAEVDORevB": return "3G"
        case "Edge", "GPRS", "CDMA1x": return "2G"
        default: return t
        }
    }

    /// Time for another check? Every `everyMiles` driven (doubled while saving data), or every `everyMinutes` parked.
    public static func shouldSample(lastTime: Date?, lastPoint: GeoPoint?, now: Date, here: GeoPoint?, everyMiles: Double,
                                    everyMinutes: Double, saving: Bool) -> Bool {
        guard let lastTime else { return true }
        let factor = saving ? 2.0 : 1.0
        let dt = now.timeIntervalSince(lastTime)
        if dt < 15 { return false }
        if dt >= everyMinutes * 60 * factor { return true }
        if let a = lastPoint, let b = here, Geo.distanceMiles(a, b) >= everyMiles * factor { return true }
        return false
    }

    /// Merges samples from another device's file (same time and device = same sample).
    public static func merge(_ incoming: [SignalSample], into list: [SignalSample]) -> [SignalSample] {
        var seen = Set(list.map { "\($0.device)|\(Int($0.time.timeIntervalSince1970))" })
        var out = list
        for s in incoming where seen.insert("\(s.device)|\(Int(s.time.timeIntervalSince1970))").inserted { out.append(s) }
        return out.sorted { $0.time < $1.time }
    }

    public static func csv(_ samples: [SignalSample]) -> String {
        ExportKit.csv(header: ["time", "lat", "lon", "device", "interface", "expensive", "constrained", "radio", "data_worked", "latency_ms"],
                      rows: samples.map { s in
                          [ISO8601.string(s.time), s.lat.map { String(format: "%.6f", $0) } ?? "", s.lon.map { String(format: "%.6f", $0) } ?? "",
                           s.device, s.interface, s.expensive ? "1" : "0", s.constrained ? "1" : "0", s.radio ?? "",
                           s.dataWorked ? "1" : "0", s.latencyMs.map(String.init) ?? ""]
                      })
    }

    /// The format of a signal log file shared between devices.
    public struct File: Codable, Sendable {
        public var format: String
        public var version: Int
        public var samples: [SignalSample]

        public static let formatName = "ultimate-chase-signal"

        public init(samples: [SignalSample]) {
            format = Self.formatName
            version = 1
            self.samples = samples
        }
    }

    public static func encodeFile(_ samples: [SignalSample]) throws -> Data {
        try JSONEncoder.chaseKit.encode(File(samples: samples))
    }

    /// Reads a signal file (or a chase export, whose extras carry the samples).
    public static func decodeFile(_ data: Data) throws -> [SignalSample] {
        if let f = try? JSONDecoder.chaseKit.decode(File.self, from: data), f.format == File.formatName { return f.samples }
        let export = try ExportKit.decode(data)
        guard let extras = export.extras[ChaseLogInfo.moduleID], let s = extras.objectValue?["signal"] else { return [] }
        return try s.decode([SignalSample].self)
    }

    /// Share of checks where data worked.
    public static func workedPercent(_ samples: [SignalSample]) -> Int? {
        guard !samples.isEmpty else { return nil }
        return Int((Double(samples.filter(\.dataWorked).count) / Double(samples.count) * 100).rounded())
    }
}
