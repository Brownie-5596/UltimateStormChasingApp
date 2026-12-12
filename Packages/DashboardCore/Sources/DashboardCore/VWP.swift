import Foundation
import StormRadioCore

/// One row of a NEXRAD VAD Wind Profile (VWP, Level III product 48).
public struct VWPRow: Codable, Hashable, Sendable {
    /// Feet above sea level.
    public var altitudeFeetMSL: Double
    public var u: Double   // m/s
    public var v: Double   // m/s
    public var rmsKnots: Double?
}

/// The radar's latest wind profile.
public struct VWPProfile: Codable, Hashable, Sendable {
    public var radar: String
    public var time: Date?
    /// Radar antenna height, feet above sea level (from the product header), if found.
    public var radarFeetMSL: Double?
    public var rows: [VWPRow]

    /// Winds by height above the radar (m), using the radar height when the header gives it, else the lowest gate.
    public func profile(surfaceWind: WindVector? = nil) -> WindProfile {
        let base = radarFeetMSL ?? (rows.map(\.altitudeFeetMSL).min() ?? 0)
        var levels = rows.map { r in
            WindLevel(heightAGL: max(0, (r.altitudeFeetMSL - base) * 0.3048),
                      wind: WindVector(u: r.u * WindVector.knotsPerMS, v: r.v * WindVector.knotsPerMS))
        }
        if let s = surfaceWind { levels.append(WindLevel(heightAGL: 0, wind: s)) }
        return WindProfile(levels)
    }
}

public enum VWPParser {
    /// `https://tgftp.nws.noaa.gov/SL.us008001/DF.of/DC.radar/DS.48vwp/SI.koax/sn.last`
    public static func url(radar: String) -> URL? {
        let id = radar.lowercased()
        guard id.count == 4, id.allSatisfy({ $0.isLetter }) else { return nil }
        return URL(string: "https://tgftp.nws.noaa.gov/SL.us008001/DF.of/DC.radar/DS.48vwp/SI.\(id)/sn.last")
    }

    /// Reads the text table of the Level III product: no Level III decoder needed.
    public static func parse(_ data: Data, radar: String) throws -> VWPProfile {
        let bytes = [UInt8](data)
        // Printable text only: control bytes (the 2-byte line lengths, page ends) become line breaks.
        var text = ""
        text.reserveCapacity(bytes.count)
        for b in bytes { text.unicodeScalars.append(b >= 0x20 && b < 0x7F ? UnicodeScalar(b) : "\n") }
        guard let first = text.range(of: "VAD Algorithm Output") else { throw DashboardParseError.format("radar wind profile") }
        var time: Date?
        let headLine = text[first.upperBound...].prefix(40)
        let parts = headLine.split(separator: " ", omittingEmptySubsequences: true)
        if parts.count >= 2 { time = DashboardDates.utc("\(parts[0]) \(parts[1])", format: "MM/dd/yy HH:mm") }

        var byAltitude: [Double: VWPRow] = [:]
        for line in text[first.lowerBound...].split(separator: "\n") {
            var tokens = line.split(separator: " ").map(String.init)
            if let t = tokens.first, Double(t) == nil, t.count == 1 { tokens.removeFirst() }   // line-length byte
            guard tokens.count == 10, tokens[0].count == 3, let alt = Double(tokens[0]),
                  let u = Double(tokens[1]), let v = Double(tokens[2]) else { continue }
            byAltitude[alt * 100] = VWPRow(altitudeFeetMSL: alt * 100, u: u, v: v, rmsKnots: Double(tokens[6]))
        }
        guard !byAltitude.isEmpty else { throw DashboardParseError.empty("radar wind profile") }
        return VWPProfile(radar: radar.uppercased(), time: time, radarFeetMSL: radarHeight(bytes),
                          rows: byAltitude.values.sorted { $0.altitudeFeetMSL < $1.altitudeFeetMSL })
    }

    /// Radar height (ft MSL) from the product description block: after the WMO lines, an 18-byte message header,
    /// then -1, latitude, longitude (int32 / 1000) and height (int16, feet).
    static func radarHeight(_ b: [UInt8]) -> Double? {
        // Skip the two text lines ("SDUS33 KOAX 122010", "NVWOAX"), each ending in \r\r\n.
        var i = 0, lines = 0
        while i + 2 < b.count && lines < 2 {
            if b[i] == 0x0D && b[i + 1] == 0x0D && b[i + 2] == 0x0A { lines += 1; i += 3 } else { i += 1 }
        }
        guard lines == 2, i + 30 <= b.count else { return nil }
        func i16(_ o: Int) -> Int { Int(Int16(bitPattern: UInt16(b[o]) << 8 | UInt16(b[o + 1]))) }
        func i32(_ o: Int) -> Int {
            Int(Int32(bitPattern: UInt32(b[o]) << 24 | UInt32(b[o + 1]) << 16 | UInt32(b[o + 2]) << 8 | UInt32(b[o + 3])))
        }
        guard i16(i) == 48, i16(i + 18) == -1 else { return nil }
        let lat = Double(i32(i + 20)) / 1000, lon = Double(i32(i + 24)) / 1000
        let h = Double(i16(i + 28))
        guard abs(lat) <= 90, abs(lon) <= 180, h > -500, h < 15000 else { return nil }
        return h
    }
}
