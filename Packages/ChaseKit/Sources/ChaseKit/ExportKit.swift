import Foundation

/// A moment marked during a chase (spec 06 fills these; the PC tools line them up with footage).
public struct ExportMark: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var time: Date
    public var lat: Double?
    public var lon: Double?
    /// Degrees clockwise from true north.
    public var heading: Double?
    /// "tornado", "lightning", "hail", "structure", "funny"… free text.
    public var label: String?
    public var note: String?

    public init(id: String = UUID().uuidString, time: Date, lat: Double? = nil, lon: Double? = nil, heading: Double? = nil,
                label: String? = nil, note: String? = nil) {
        self.id = id
        self.time = time
        self.lat = lat
        self.lon = lon
        self.heading = heading
        self.label = label
        self.note = note
    }
}

/// The chase export every PC tool reads (spec 07 media tools, spec 13 Chase Wrapped / HUD).
///
/// JSON shape (`ExportKit.json`): `{"format": "ultimate-chase-export", "version": 1, "title": …, "start": …, "end": …,
/// "exportedAt": …, "app": …, "track": [TrackPoint], "marks": [ExportMark], "extras": {<module id>: any JSON}}`.
/// Modules put their own data (warnings you were inside, storm reports, the decision journal, Kestrel readings…)
/// under `extras["<module id>"]` and document it in their own folder.
public struct ChaseExport: Codable, Hashable, Sendable {
    public static let formatName = "ultimate-chase-export"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var title: String
    public var start: Date
    public var end: Date
    public var exportedAt: Date
    /// App name and version that made the file, e.g. "Ultimate Chase 0.3.12".
    public var app: String
    public var track: [TrackPoint]
    public var marks: [ExportMark]
    public var extras: [String: JSONValue]

    public init(title: String, start: Date, end: Date, exportedAt: Date = Date(), app: String = "Ultimate Chase",
                track: [TrackPoint] = [], marks: [ExportMark] = [], extras: [String: JSONValue] = [:]) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.title = title
        self.start = start
        self.end = end
        self.exportedAt = exportedAt
        self.app = app
        self.track = track
        self.marks = marks
        self.extras = extras
    }
}

/// GPX, JSON and CSV writers for chase data. Times are UTC ISO 8601 everywhere.
public enum ExportKit {
    public enum Kind: String, CaseIterable, Sendable {
        case gpx, json, csv
        public var fileExtension: String { rawValue }
    }

    // MARK: JSON

    public static func json(_ export: ChaseExport) throws -> Data {
        try JSONEncoder.chaseKit.encode(export)
    }

    public static func decode(_ data: Data) throws -> ChaseExport {
        try JSONDecoder.chaseKit.decode(ChaseExport.self, from: data)
    }

    // MARK: GPX

    /// GPX 1.1: the track as one `<trk>` (speed and course in `<extensions>`), marks as `<wpt>`s.
    public static func gpx(_ export: ChaseExport) -> String {
        var s = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="\(xml(export.app))" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>\(xml(export.title))</name><time>\(ISO8601.string(export.exportedAt))</time></metadata>

        """
        for m in export.marks {
            guard let lat = m.lat, let lon = m.lon else { continue }
            s += "  <wpt lat=\"\(coord(lat))\" lon=\"\(coord(lon))\"><time>\(ISO8601.string(m.time))</time>"
            s += "<name>\(xml(m.label ?? "Mark"))</name>"
            if let note = m.note, !note.isEmpty { s += "<desc>\(xml(note))</desc>" }
            s += "<type>mark</type></wpt>\n"
        }
        s += "  <trk><name>\(xml(export.title))</name><trkseg>\n"
        for p in export.track {
            s += "    <trkpt lat=\"\(coord(p.lat))\" lon=\"\(coord(p.lon))\">"
            if let a = p.altitude { s += "<ele>\(num(a, 1))</ele>" }
            s += "<time>\(ISO8601.string(p.time))</time>"
            if p.speed != nil || p.course != nil {
                s += "<extensions>"
                if let v = p.speed { s += "<speed>\(num(v, 2))</speed>" }
                if let c = p.course { s += "<course>\(num(c, 1))</course>" }
                s += "</extensions>"
            }
            s += "</trkpt>\n"
        }
        s += "  </trkseg></trk>\n</gpx>\n"
        return s
    }

    // MARK: CSV

    /// One row per track point: time, lat, lon, altitude_m, speed_mps, course_deg, accuracy_m.
    public static func trackCSV(_ points: [TrackPoint]) -> String {
        csv(header: ["time", "lat", "lon", "altitude_m", "speed_mps", "course_deg", "accuracy_m"],
            rows: points.map { p in
                [ISO8601.string(p.time), coord(p.lat), coord(p.lon), opt(p.altitude, 1), opt(p.speed, 2), opt(p.course, 1), opt(p.accuracy, 0)]
            })
    }

    /// One row per mark: time, lat, lon, heading_deg, label, note, id.
    public static func marksCSV(_ marks: [ExportMark]) -> String {
        csv(header: ["time", "lat", "lon", "heading_deg", "label", "note", "id"],
            rows: marks.map { m in
                [ISO8601.string(m.time), m.lat.map(coord) ?? "", m.lon.map(coord) ?? "", opt(m.heading, 1), m.label ?? "", m.note ?? "", m.id]
            })
    }

    /// RFC 4180 CSV (fields with commas, quotes or line breaks are quoted). Lines end with CRLF so Excel is happy.
    public static func csv(header: [String], rows: [[String]]) -> String {
        ([header] + rows).map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    // MARK: Names

    /// "chase-2026-05-14-pierce-county-tornado.gpx" (date in UTC from `start`).
    public static func fileName(for export: ChaseExport, kind: Kind, suffix: String = "") -> String {
        let day = TrackStore.dayString(export.start)
        let slug = export.title.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        let base = slug.isEmpty ? "chase-\(day)" : "chase-\(day)-\(slug.prefix(60))"
        return base + (suffix.isEmpty ? "" : "-\(suffix)") + ".\(kind.fileExtension)"
    }

    // MARK: Helpers

    static func field(_ s: String) -> String {
        guard s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func coord(_ v: Double) -> String { String(format: "%.6f", v) }
    static func num(_ v: Double, _ digits: Int) -> String { String(format: "%.\(digits)f", v) }
    static func opt(_ v: Double?, _ digits: Int) -> String { v.map { num($0, digits) } ?? "" }
}
