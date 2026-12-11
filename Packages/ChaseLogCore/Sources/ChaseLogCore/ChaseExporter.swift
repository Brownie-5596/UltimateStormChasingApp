import Foundation
import ChaseKit
import StormRadioCore

/// What the chase log puts in a chase export's `extras["chaselog"]` (read by spec 07 media tools and spec 13 Chase
/// Wrapped / HUD). See docs/specs/06-chase-tab.md, Status, for the shape.
public struct ChaseLogExtras: Codable, Sendable {
    public var format: String
    public var version: Int
    /// The whole chase record: decision journal, journal entries, tornado count, largest hail, notes, tags, photos
    /// (file names), fuel, expenses, Kestrel readings, warning versions (polygons) and nearby storm reports.
    public var chase: ChaseRecord
    public var summary: ChaseSummary
    /// Marks with every detail (source, accuracy, speed). The top-level `marks` has the common fields.
    public var marks: [ChaseMark]
    public var recoveries: [RecoveryRecord]
    public var signal: [SignalSample]?
    /// IANA time zone of the chase and its UTC offset at the start (seconds), for camera clocks set to local time.
    public var timeZone: String
    public var utcOffsetSeconds: Int

    public static let formatName = "chaselog-extras"
}

/// The season file: every chase of a year in one file.
public struct SeasonExport: Codable, Sendable {
    public var format: String
    public var version: Int
    public var year: Int
    public var exportedAt: Date
    public var app: String
    public var totals: SeasonTotals
    public var chases: [ChaseExport]

    public static let formatName = "ultimate-chase-season"
}

public enum ChaseExporter {
    public struct Bundle: Sendable {
        public var export: ChaseExport
        public var extras: ChaseLogExtras
    }

    /// Builds the export for one chase.
    public static func export(chase: ChaseRecord, track: [TrackPoint], marks: [ChaseMark], recoveries: [RecoveryRecord],
                              signal: [SignalSample]?, homes: [HomePlace], app: String, now: Date = Date()) -> Bundle {
        let end = chase.effectiveEnd(now: now)
        let pts = track.filter { $0.time >= chase.start && $0.time <= end }.sorted { $0.time < $1.time }
        let ms = marks.filter { $0.time >= chase.start && $0.time <= end }.sorted { $0.time < $1.time }
        let recs = recoveries.filter { $0.chaseID == chase.id || ($0.start >= chase.start && $0.start <= end) }
        let summary = chase.isOpen || chase.summary == nil ? ChaseStats.summarize(chase: chase, points: pts, homes: homes, now: now) : chase.summary!
        var c = chase
        c.summary = nil
        let extras = ChaseLogExtras(format: ChaseLogExtras.formatName, version: 1, chase: c, summary: summary, marks: ms, recoveries: recs,
                                    signal: signal?.filter { $0.time >= chase.start && $0.time <= end },
                                    timeZone: chase.timeZoneID, utcOffsetSeconds: chase.timeZone.secondsFromGMT(for: chase.start))
        var export = ChaseExport(title: chase.title, start: chase.start, end: end, exportedAt: now, app: app, track: pts, marks: ms.map(\.exportMark))
        export.extras[ChaseLogInfo.moduleID] = try? JSONValue.from(extras)
        return Bundle(export: export, extras: extras)
    }

    public static func season(year: Int, totals: SeasonTotals, chases: [ChaseExport], app: String, now: Date = Date()) -> SeasonExport {
        SeasonExport(format: SeasonExport.formatName, version: 1, year: year, exportedAt: now, app: app, totals: totals, chases: chases)
    }

    public static func json<T: Encodable>(_ value: T) throws -> Data { try JSONEncoder.chaseKit.encode(value) }

    /// GPX with one `<trk>` per chase and every mark as a `<wpt>` (the season map in other apps).
    public static func seasonGPX(_ s: SeasonExport) -> String {
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="\(xml(s.app))" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>Chase season \(s.year)</name><time>\(ISO8601.string(s.exportedAt))</time></metadata>

        """
        for c in s.chases {
            for m in c.marks {
                guard let lat = m.lat, let lon = m.lon else { continue }
                out += "  <wpt lat=\"\(coord(lat))\" lon=\"\(coord(lon))\"><time>\(ISO8601.string(m.time))</time><name>\(xml(m.label ?? "Mark"))</name>"
                if let n = m.note, !n.isEmpty { out += "<desc>\(xml(n))</desc>" }
                out += "<type>mark</type></wpt>\n"
            }
        }
        for c in s.chases {
            out += "  <trk><name>\(xml(c.title))</name><trkseg>\n"
            for p in c.track {
                out += "    <trkpt lat=\"\(coord(p.lat))\" lon=\"\(coord(p.lon))\">"
                if let a = p.altitude { out += "<ele>\(String(format: "%.1f", a))</ele>" }
                out += "<time>\(ISO8601.string(p.time))</time></trkpt>\n"
            }
            out += "  </trkseg></trk>\n"
        }
        out += "</gpx>\n"
        return out
    }

    // MARK: CSV files

    /// Every CSV for one chase, by file suffix: track, marks, warnings, reports, costs, kestrel, journal, signal.
    public static func csvFiles(_ b: Bundle) -> [(suffix: String, text: String)] {
        let e = b.export, x = b.extras
        var files: [(String, String)] = [
            ("track", ExportKit.trackCSV(e.track)),
            ("marks", marksCSV(x.marks)),
            ("warnings", warningsCSV(x.summary.warningsInside)),
            ("reports", reportsCSV(x.chase.reports)),
            ("costs", costsCSV(x.chase)),
            ("kestrel", kestrelCSV(x.chase.kestrel)),
            ("journal", journalCSV(x.chase)),
        ]
        if !x.recoveries.isEmpty { files.append(("recoveries", recoveriesCSV(x.recoveries))) }
        if let s = x.signal, !s.isEmpty { files.append(("signal", SignalLog.csv(s))) }
        return files
    }

    /// Marks with the extra columns (source, accuracy, speed). The first six columns match ExportKit's marks CSV.
    public static func marksCSV(_ marks: [ChaseMark]) -> String {
        ExportKit.csv(header: ["time", "lat", "lon", "heading_deg", "label", "note", "id", "source", "accuracy_m", "speed_mph", "position_delay_s"],
                      rows: marks.map { m in
                          [ISO8601.string(m.time), m.lat.map(coord) ?? "", m.lon.map(coord) ?? "", opt(m.heading, 1), m.label ?? "", m.note ?? "",
                           m.id, m.source.rawValue, opt(m.accuracy, 0), opt(m.speed.map { $0 * 2.236936 }, 1), opt(m.positionDelaySeconds, 0)]
                      })
    }

    public static func warningsCSV(_ list: [WarningInside]) -> String {
        ExportKit.csv(header: ["event", "key", "office", "first_inside", "last_inside", "minutes_inside", "tornado", "max_hail_in", "max_wind_mph", "damage_tag", "pds", "emergency"],
                      rows: list.map { w in
                          [w.event, w.key, w.office ?? "", ISO8601.string(w.firstInside), ISO8601.string(w.lastInside), String(format: "%.1f", w.seconds / 60),
                           w.tornadoDetection ?? "", opt(w.maxHailInches, 2), w.maxWindMPH.map(String.init) ?? "", w.damageTag ?? "",
                           w.pds ? "1" : "0", w.emergency ? "1" : "0"]
                      })
    }

    public static func reportsCSV(_ list: [NearbyReport]) -> String {
        ExportKit.csv(header: ["time", "lat", "lon", "type", "magnitude", "unit", "place", "county", "state", "source", "closest_miles", "remark"],
                      rows: list.map { r in
                          [ISO8601.string(r.time), coord(r.lat), coord(r.lon), r.typeText, opt(r.magnitude, 2), r.unit ?? "", r.place ?? "",
                           r.county ?? "", r.state ?? "", r.source, String(format: "%.1f", r.closestMiles), r.remark ?? ""]
                      })
    }

    public static func costsCSV(_ c: ChaseRecord) -> String {
        var rows: [[String]] = c.fuel.map { f in
            [ISO8601.string(f.time), "fuel", opt(f.cost, 2), opt(f.gallons, 3), opt(f.pricePerGallon, 3), opt(f.odometer, 0), f.place ?? "", f.note ?? ""]
        }
        rows += c.expenses.map { x in [ISO8601.string(x.time), x.kind.rawValue, String(format: "%.2f", x.amount), "", "", "", "", x.note ?? ""] }
        rows.sort { $0[0] < $1[0] }
        return ExportKit.csv(header: ["time", "kind", "amount_usd", "gallons", "price_per_gallon", "odometer", "place", "note"], rows: rows)
    }

    public static func kestrelCSV(_ list: [KestrelReading]) -> String {
        ExportKit.csv(header: ["time", "lat", "lon", "temp_f", "dewpoint_f", "humidity_pct", "wind_mph", "wind_avg_mph", "gust_mph", "wind_from_deg",
                               "pressure_inhg", "wind_chill_f", "heat_index_f", "note"],
                      rows: list.map { k in
                          [ISO8601.string(k.time), k.lat.map(coord) ?? "", k.lon.map(coord) ?? "", opt(k.tempF, 1), opt(k.dewpointF, 1), opt(k.humidity, 0),
                           opt(k.windMph, 1), opt(k.windAvgMph, 1), opt(k.gustMph, 1), opt(k.windFromDegrees, 0), opt(k.pressureInHg, 2),
                           opt(k.windChillF, 0), opt(k.heatIndexF, 0), k.note ?? ""]
                      })
    }

    public static func journalCSV(_ c: ChaseRecord) -> String {
        var rows: [[String]] = [
            ["", "target", c.journal.target], ["", "reasoning", c.journal.reasoning], ["", "backup target", c.journal.backupTarget],
            ["", "set up at", c.journal.setupPlace], ["", "what happened", c.journal.whatHappened], ["", "lessons", c.journal.lessons],
            ["", "tornadoes", String(c.tornadoCount)], ["", "largest hail (in)", opt(c.largestHailInches, 2)], ["", "notes", c.notes],
        ]
        rows += c.journalEntries.sorted { $0.time < $1.time }.map { [ISO8601.string($0.time), "entry", $0.text] }
        return ExportKit.csv(header: ["time", "field", "text"], rows: rows)
    }

    public static func recoveriesCSV(_ list: [RecoveryRecord]) -> String {
        ExportKit.csv(header: ["start", "end", "minutes", "lat", "lon", "place", "vehicle", "methods", "outcome", "pulls", "notes"],
                      rows: list.map { r in
                          [ISO8601.string(r.start), r.end.map(ISO8601.string) ?? "", String(format: "%.0f", r.durationSeconds() / 60),
                           r.lat.map(coord) ?? "", r.lon.map(coord) ?? "", r.place, r.vehicle.title, r.methods.map(\.title).joined(separator: "; "),
                           r.outcome.title, String(r.gearUse.map(\.pulls).reduce(0, +)), r.notes]
                      })
    }

    /// One row per chase of the season.
    public static func seasonCSV(_ chases: [ChaseRecord]) -> String {
        ExportKit.csv(header: ["start", "end", "title", "hours", "miles", "states", "counties", "tornadoes", "largest_hail_in", "warnings_inside",
                               "warning_minutes", "fuel_usd", "total_cost_usd", "target", "lessons"],
                      rows: chases.map { c in
                          let s = c.summary
                          return [ISO8601.string(c.start), c.end.map(ISO8601.string) ?? "", c.title, opt(s?.hours, 2), opt(s?.miles, 1),
                                  (s?.states ?? []).joined(separator: " "), String(s?.counties.count ?? 0), String(c.tornadoCount),
                                  opt(c.largestHailInches, 2), String(s?.warningsInside.count ?? 0), String(s?.warningMinutes ?? 0),
                                  String(format: "%.2f", c.fuelCost), String(format: "%.2f", c.totalCost), c.journal.target, c.journal.lessons]
                      })
    }

    // MARK: Helpers

    static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
    static func coord(_ v: Double) -> String { String(format: "%.6f", v) }
    static func opt(_ v: Double?, _ digits: Int) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "" }
}
