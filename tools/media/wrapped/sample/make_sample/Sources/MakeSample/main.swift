import ChaseKit
import ChaseLogCore
import Foundation
import StormRadioCore

// Everything here is made up. The place names and roads are real, but this storm, this drive, these warnings and these
// people never happened. The files are written by the app's own export code (ChaseExporter / ExportKit).

let appName = "Ultimate Chase (SAMPLE DATA)"
let zone = "America/Chicago"

func at(_ s: String) -> Date { ISO8601.parse(s)! }

struct Leg { var lat: Double; var lon: Double; var arrive: String; var leave: String? = nil }

/// Drives from stop to stop: a point every `step` seconds while moving, one a minute while parked (like the app).
func track(_ legs: [Leg], step: Double) -> [TrackPoint] {
    var out: [TrackPoint] = []
    for i in 1..<legs.count {
        let a = legs[i - 1], b = legs[i]
        let t0 = at(a.leave ?? a.arrive), t1 = at(b.arrive)
        let miles = Geo.distanceMiles(GeoPoint(lat: a.lat, lon: a.lon), GeoPoint(lat: b.lat, lon: b.lon))
        let secs = t1.timeIntervalSince(t0)
        let dy = (b.lat - a.lat), dx = (b.lon - a.lon) * cos(a.lat * .pi / 180)
        let course = (atan2(dx, dy) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
        var t = 0.0
        while t < secs {
            let f = t / secs
            let bend = sin(f * .pi * 3) * 0.004
            out.append(TrackPoint(time: t0.addingTimeInterval(t), lat: a.lat + (b.lat - a.lat) * f + bend * abs(dx) / (abs(dx) + abs(dy) + 1e-9),
                                  lon: a.lon + (b.lon - a.lon) * f + bend * abs(dy) / (abs(dx) + abs(dy) + 1e-9), altitude: 440 + 30 * sin(f * 6),
                                  speed: miles / secs * 3600 / 2.236936 * (0.97 + 0.03 * sin(t / 40)), course: course, accuracy: 6))
            t += step
        }
        if let leave = b.leave {
            var p = t1
            while p < at(leave) {
                out.append(TrackPoint(time: p, lat: b.lat, lon: b.lon, altitude: 450, speed: 0, course: nil, accuracy: 5))
                p = p.addingTimeInterval(60)
            }
        }
    }
    let l = legs.last!
    out.append(TrackPoint(time: at(l.arrive), lat: l.lat, lon: l.lon, altitude: 420, speed: 0, course: nil, accuracy: 6))
    return out
}

func poly(_ pts: [(Double, Double)]) -> GeoShape { GeoShape(ring: pts.map { GeoPoint(lat: $0.0, lon: $0.1) }) }

func warn(_ key: String, _ id: String, _ event: String, _ from: String, _ to: String, last: String, _ shape: GeoShape, tor: String? = nil,
          hail: Double? = nil, wind: Int? = nil, damage: String? = nil, zones: Bool = false) -> WarningSnapshot {
    WarningSnapshot(key: key, messageID: "sample-\(id)", event: event, office: "NWS Bismarck ND", validFrom: at(from), validTo: at(to),
                    firstSeen: at(from).addingTimeInterval(25), lastSeen: at(last), shape: shape, fromZones: zones, tornadoDetection: tor,
                    maxHailInches: hail, maxWindMPH: wind, damageTag: damage)
}

func report(_ id: String, _ cat: ReportCategory, _ type: String, _ t: String, _ lat: Double, _ lon: Double, _ place: String, _ county: String,
            mag: Double? = nil, unit: String? = nil, remark: String? = nil) -> StormReport {
    StormReport(id: "sample-\(id)", source: .nwsLSR, category: cat, typeText: type, magnitude: mag, unit: unit, reporter: "Trained Spotter",
                place: place, county: county, state: "ND", remark: remark, point: GeoPoint(lat: lat, lon: lon), eventTime: at(t), office: "BIS")
}

struct Made { var chase: ChaseRecord; var bundle: ChaseExporter.Bundle; var marks: [ChaseMark]; var recoveries: [RecoveryRecord] }

func make(_ c0: ChaseRecord, _ pts: [TrackPoint], _ marks: [ChaseMark], _ recoveries: [RecoveryRecord], _ reports: [StormReport]) -> Made {
    var c = c0
    c.reports = ReportMatcher.near(reports, track: pts, start: c.start, end: c.end!, radiusMiles: 10)
    let homes = [HomePlace(id: "sample-home", name: "Sample base", lat: pts[0].lat, lon: pts[0].lon)]
    var ms = marks
    for i in ms.indices where ms[i].lat == nil {
        if let p = pts.last(where: { $0.time <= ms[i].time }) { ms[i].locate(p) }
    }
    c.summary = ChaseStats.summarize(chase: c, points: pts, homes: homes)
    let b = ChaseExporter.export(chase: c, track: pts, marks: ms, recoveries: recoveries, signal: nil, homes: homes, app: appName, now: at("2026-12-01T18:00:00Z"))
    return Made(chase: c, bundle: b, marks: ms, recoveries: recoveries)
}

func mark(_ n: Int, _ t: String, _ label: String?, _ note: String? = nil) -> ChaseMark {
    ChaseMark(id: "sample-mark-\(n)", time: at(t), label: label, note: note, source: .screen)
}

// MARK: 1. The supercell day (the full example)

func supercell(step: Double) -> Made {
    let pts = track([
        Leg(lat: 46.829, lon: -100.72, arrive: "2026-06-09T18:05:00Z"),
        Leg(lat: 46.862, lon: -99.92, arrive: "2026-06-09T18:38:00Z", leave: "2026-06-09T18:52:00Z"),
        Leg(lat: 46.885, lon: -99.30, arrive: "2026-06-09T19:18:00Z"),
        Leg(lat: 46.897, lon: -98.71, arrive: "2026-06-09T19:43:00Z", leave: "2026-06-09T21:55:00Z"),
        Leg(lat: 47.060, lon: -98.83, arrive: "2026-06-09T22:09:00Z", leave: "2026-06-09T22:31:00Z"),
        Leg(lat: 47.150, lon: -98.86, arrive: "2026-06-09T22:39:00Z", leave: "2026-06-09T23:12:00Z"),
        Leg(lat: 47.120, lon: -98.66, arrive: "2026-06-09T23:25:00Z", leave: "2026-06-09T23:47:00Z"),
        Leg(lat: 47.135, lon: -98.45, arrive: "2026-06-09T23:59:00Z", leave: "2026-06-10T00:08:00Z"),
        Leg(lat: 47.190, lon: -98.20, arrive: "2026-06-10T00:24:00Z", leave: "2026-06-10T00:41:00Z"),
        Leg(lat: 46.923, lon: -98.00, arrive: "2026-06-10T01:06:00Z", leave: "2026-06-10T01:40:00Z"),
        Leg(lat: 46.897, lon: -98.71, arrive: "2026-06-10T02:12:00Z"),
        Leg(lat: 46.885, lon: -99.30, arrive: "2026-06-10T02:38:00Z"),
        Leg(lat: 46.862, lon: -99.92, arrive: "2026-06-10T03:05:00Z"),
        Leg(lat: 46.829, lon: -100.72, arrive: "2026-06-10T03:40:00Z"),
    ], step: step)
    var c = ChaseRecord(id: "sample-supercell", title: "SAMPLE: Pingree supercell", start: at("2026-06-09T18:05:00Z"), end: at("2026-06-10T03:40:00Z"), timeZoneID: zone)
    c.journal = DecisionJournal(target: "Triple point near Jamestown", reasoning: "Backed winds and 70s dewpoints east of the low.",
                                backupTarget: "Dry line near Steele", setupPlace: "Jamestown", whatHappened: "One storm went up on the triple point and stayed alone.",
                                lessons: "Stay ahead of the hook; the north road was mud.")
    c.journalEntries = [
        JournalEntry(id: "sample-j1", time: at("2026-06-09T21:48:00Z"), text: "First echo southwest of Carrington, going north on 281"),
        JournalEntry(id: "sample-j2", time: at("2026-06-09T23:14:00Z"), text: "Dropping southeast to stay ahead of the hook"),
    ]
    c.tornadoCount = 1
    c.largestHailInches = 1.75
    c.tags = ["tornado"]
    c.fuel = [FuelFill(id: "sample-f1", time: at("2026-06-09T19:50:00Z"), gallons: 18.4, pricePerGallon: 3.29, place: "Jamestown")]
    c.kestrel = [
        KestrelReading(id: "sample-k1", time: at("2026-06-09T20:30:00Z"), lat: 46.897, lon: -98.71, tempF: 86, dewpointF: 71, windMph: 17, gustMph: 24, windFromDegrees: 150, pressureInHg: 29.42).completed(),
        KestrelReading(id: "sample-k2", time: at("2026-06-09T22:48:00Z"), lat: 47.15, lon: -98.86, tempF: 82, dewpointF: 72, windMph: 21, gustMph: 31, windFromDegrees: 130, pressureInHg: 29.31).completed(),
        KestrelReading(id: "sample-k3", time: at("2026-06-09T23:33:00Z"), lat: 47.12, lon: -98.66, tempF: 78, dewpointF: 71, windMph: 26, gustMph: 38, windFromDegrees: 110, pressureInHg: 29.27).completed(),
    ]
    c.photos = [PhotoRef(id: "sample-p1", fileName: "sample_photo_2.jpg", time: at("2026-06-09T23:44:00Z"), caption: "Looking northwest from the gravel")]
    c.warnings = [
        warn("KBIS.SV.W.0101", "sv1a", "Severe Thunderstorm Warning", "2026-06-09T22:34:00Z", "2026-06-09T23:20:00Z", last: "2026-06-09T23:19:00Z",
             poly([(47.02, -99.25), (47.33, -99.20), (47.40, -98.66), (47.02, -98.62)]), tor: "POSSIBLE", hail: 1.75, wind: 60),
        warn("KBIS.TO.W.0014", "to1a", "Tornado Warning", "2026-06-09T23:14:00Z", "2026-06-10T00:00:00Z", last: "2026-06-09T23:40:30Z",
             poly([(47.04, -98.98), (47.24, -98.99), (47.36, -98.34), (47.06, -98.33)]), tor: "RADAR INDICATED", hail: 2.0),
        warn("KBIS.TO.W.0014", "to1b", "Tornado Warning", "2026-06-09T23:41:00Z", "2026-06-10T00:00:00Z", last: "2026-06-09T23:59:30Z",
             poly([(47.08, -98.76), (47.25, -98.77), (47.36, -98.34), (47.06, -98.33)]), tor: "OBSERVED", hail: 2.0, damage: "CONSIDERABLE"),
        warn("KBIS.TO.W.0015", "to2a", "Tornado Warning", "2026-06-09T23:56:00Z", "2026-06-10T00:45:00Z", last: "2026-06-10T00:31:00Z",
             poly([(47.12, -98.52), (47.32, -98.54), (47.46, -97.94), (47.14, -97.92)]), tor: "RADAR INDICATED", hail: 1.5),
        warn("KFGF.SV.W.0088", "sv2a", "Severe Thunderstorm Warning", "2026-06-10T00:29:00Z", "2026-06-10T01:15:00Z", last: "2026-06-10T01:12:00Z",
             poly([(47.16, -98.12), (47.44, -98.10), (47.55, -97.45), (47.18, -97.44)]), hail: 1.25, wind: 70),
    ]
    let marks = [
        mark(1, "2026-06-09T22:41:12Z", "structure"), mark(2, "2026-06-09T23:18:40Z", "wall cloud", "Rotating slowly"),
        mark(3, "2026-06-09T23:31:05Z", "funnel"), mark(4, "2026-06-09T23:42:18Z", "tornado", "On the ground, northwest of me"),
        mark(5, "2026-06-10T00:12:30Z", "hail", "Golf balls on the hood"), mark(6, "2026-06-10T00:35:00Z", "lightning"),
        mark(7, "2026-06-10T03:36:00Z", nil, "Back at base"),
    ]
    let reports = [
        report("r1", .hail, "hail", "2026-06-09T22:52:00Z", 47.18, -98.92, "2 WNW Pingree", "Stutsman", mag: 1.5, unit: "inch"),
        report("r2", .tornado, "tornado", "2026-06-09T23:43:00Z", 47.178, -98.635, "4 W Courtenay", "Stutsman", remark: "Sample report."),
        report("r3", .hail, "hail", "2026-06-10T00:10:00Z", 47.18, -98.40, "4 WSW Wimbledon", "Barnes", mag: 2.0, unit: "inch"),
        report("r4", .windGust, "thunderstorm wind gust", "2026-06-10T00:38:00Z", 47.20, -98.18, "1 E Dazey", "Barnes", mag: 64, unit: "mph"),
    ]
    return make(c, pts, marks, [], reports)
}

// MARK: 2. Three more short ones, so the season has something to add up

func hailDay() -> Made {
    let pts = track([
        Leg(lat: 44.08, lon: -103.20, arrive: "2026-07-03T19:00:00Z"), Leg(lat: 43.84, lon: -101.90, arrive: "2026-07-03T20:10:00Z", leave: "2026-07-03T21:30:00Z"),
        Leg(lat: 43.67, lon: -99.35, arrive: "2026-07-03T23:30:00Z"), Leg(lat: 43.72, lon: -98.03, arrive: "2026-07-04T00:35:00Z"),
        Leg(lat: 44.37, lon: -100.33, arrive: "2026-07-04T02:55:00Z"),
    ], step: 60)
    var c = ChaseRecord(id: "sample-hail", title: "SAMPLE: Badlands hail", start: at("2026-07-03T19:00:00Z"), end: at("2026-07-04T02:55:00Z"), timeZoneID: zone)
    c.largestHailInches = 2.75
    c.journal.target = "Upslope east of the Black Hills"
    c.warnings = [warn("KUNR.SV.W.0140", "u1", "Severe Thunderstorm Warning", "2026-07-03T21:20:00Z", "2026-07-03T22:15:00Z", last: "2026-07-03T22:12:00Z",
                       poly([(43.6, -102.1), (44.0, -102.1), (44.0, -101.0), (43.6, -101.0)]), hail: 2.75, wind: 70)]
    c.fuel = [FuelFill(id: "sample-f2", time: at("2026-07-03T20:20:00Z"), gallons: 22, pricePerGallon: 3.4)]
    return make(c, pts, [mark(20, "2026-07-03T21:42:00Z", "hail")], [], [])
}

func bust() -> Made {
    let pts = track([
        Leg(lat: 42.03, lon: -97.42, arrive: "2026-05-17T18:00:00Z"), Leg(lat: 40.92, lon: -98.34, arrive: "2026-05-17T19:40:00Z", leave: "2026-05-17T22:50:00Z"),
        Leg(lat: 39.83, lon: -98.55, arrive: "2026-05-18T00:15:00Z"), Leg(lat: 42.03, lon: -97.42, arrive: "2026-05-18T03:20:00Z"),
    ], step: 60)
    var c = ChaseRecord(id: "sample-bust", title: "SAMPLE: Cap bust", start: at("2026-05-17T18:00:00Z"), end: at("2026-05-18T03:20:00Z"), timeZoneID: zone)
    c.tags = ["bust"]
    return make(c, pts, [], [], [])
}

func blizzard() -> Made {
    let pts = track([
        Leg(lat: 46.92, lon: -98.00, arrive: "2026-01-17T16:00:00Z"), Leg(lat: 46.89, lon: -97.21, arrive: "2026-01-17T16:55:00Z", leave: "2026-01-17T17:50:00Z"),
        Leg(lat: 46.28, lon: -96.88, arrive: "2026-01-17T19:05:00Z", leave: "2026-01-17T19:40:00Z"), Leg(lat: 45.55, lon: -96.95, arrive: "2026-01-17T21:10:00Z"),
        Leg(lat: 46.92, lon: -98.00, arrive: "2026-01-18T00:10:00Z"),
    ], step: 60)
    var c = ChaseRecord(id: "sample-blizzard", title: "SAMPLE: I-29 ground blizzard", start: at("2026-01-17T16:00:00Z"), end: at("2026-01-18T00:10:00Z"), timeZoneID: zone)
    c.tags = ["winter", "ground blizzard"]
    c.journal.target = "Open country along I-29"
    c.kestrel = [KestrelReading(id: "sample-k9", time: at("2026-01-17T17:20:00Z"), lat: 46.89, lon: -97.21, tempF: -4, windMph: 34, gustMph: 47, windFromDegrees: 330).completed()]
    c.warnings = [warn("KFGF.BZ.W.0002", "b1", "Blizzard Warning", "2026-01-17T12:00:00Z", "2026-01-18T06:00:00Z", last: "2026-01-18T00:09:00Z",
                       poly([(45.9, -97.9), (47.6, -97.9), (47.6, -96.6), (45.9, -96.6)]), zones: true)]
    let rec = [RecoveryRecord(id: "sample-rec1", start: at("2026-01-17T18:20:00Z"), end: at("2026-01-17T18:44:00Z"), lat: 46.63, lon: -97.06, place: "I-29 ditch",
                              vehicle: VehicleInfo(kind: .crossover), methods: [.digging, .kineticRope], outcome: .freed, chaseID: "sample-blizzard")]
    return make(c, pts, [mark(30, "2026-01-17T18:05:00Z", "ground blizzard")], rec, [])
}

// MARK: Write the files, named like the app names them

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".", isDirectory: true)
func write(_ dir: String, _ name: String, _ data: Data) throws {
    let d = out.appendingPathComponent(dir, isDirectory: true)
    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    try data.write(to: d.appendingPathComponent(name))
}
func writeChase(_ dir: String, _ m: Made) throws {
    let b = m.bundle
    try write(dir, ExportKit.fileName(for: b.export, kind: .gpx), Data(ExportKit.gpx(b.export).utf8))
    try write(dir, ExportKit.fileName(for: b.export, kind: .json), try ExportKit.json(b.export))
    for f in ChaseExporter.csvFiles(b) {
        try write(dir, ExportKit.fileName(for: b.export, kind: .csv, suffix: f.suffix), Data(f.text.utf8))
    }
}

try writeChase("chase", supercell(step: 5))
try writeChase("winter", blizzard())
let all = [blizzard(), bust(), supercell(step: 60), hailDay()]
let totals = Season.totals(year: 2026, chases: all.map(\.chase), marks: all.flatMap(\.marks), recoveries: all.flatMap(\.recoveries), timeZone: TimeZone(identifier: zone)!)
let season = ChaseExporter.season(year: 2026, totals: totals, chases: all.map(\.bundle.export), app: appName, now: at("2026-12-01T18:00:00Z"))
try write("season", "chase-season-2026.json", try ChaseExporter.json(season))
try write("season", "chase-season-2026.gpx", Data(ChaseExporter.seasonGPX(season).utf8))
try write("season", "chase-season-2026-chases.csv", Data(ChaseExporter.seasonCSV(all.map(\.chase)).utf8))
print("Wrote sample files to \(out.path)")
