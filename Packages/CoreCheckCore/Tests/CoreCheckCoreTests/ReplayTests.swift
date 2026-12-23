import XCTest
import StormRadioCore
import MapToolsCore
@testable import CoreCheckCore

/// The card on past storm days. Runs only where CORE_REPLAY names a folder with one folder per day: ProbSevere files
/// (yyyyMMdd_HHmmss.json, about every 5 minutes), `warnings.geojson` (every version of each warning) and `lsr.geojson` (reports) from the Iowa
/// Environmental Mesonet. Not in CI. The numbers are in docs/decisions/2E.md.
final class ReplayTests: XCTestCase {
    private struct Count { var storms = 0, lower = 0, high = 0, out = 0
        mutating func add(_ l: CoreVerdict.Level) { storms += 1; if l == .lower { lower += 1 } else if l == .high { high += 1 } else { out += 1 } }
        static func + (a: Count, b: Count) -> Count { Count(storms: a.storms + b.storms, lower: a.lower + b.lower, high: a.high + b.high, out: a.out + b.out) }
        var text: String { "\(storms) storms: \(lower) lower, \(high) high, \(out) stay out" }
    }

    /// Only touched on one queue.
    private final class Totals: @unchecked Sendable { var counts: [String: Count] = [:], missed: [String] = [], problems: [String] = [] }

    /// The easiest road there could be, so only the storm decides.
    static let easyRoad = CoreDrive(meeting: .ahead, road: "Test", heading: 0, enter: .init(point: .init(lat: 0, lon: 0), miles: 5, seconds: 300),
                                    leave: .init(point: .init(lat: 0, lon: 0), miles: 9, seconds: 700), side: .front, hook: nil, surfaces: [.paved: 5],
                                    before: .init(at: .init(point: .init(lat: 0, lon: 0), miles: 4, seconds: 250), road: "A", surface: .paved, heading: 90, behind: false),
                                    after: .init(at: .init(point: .init(lat: 0, lon: 0), miles: 10, seconds: 800), road: "B", surface: .paved, heading: 90, behind: false),
                                    blockedWhat: nil, blockedAt: nil, endsInCore: false, gaps: [], line: [])

    func testReplay() throws {
        guard let root = ProcessInfo.processInfo.environment["CORE_REPLAY"] else { throw XCTSkip("no storm days here") }
        let days = try FileManager.default.contentsOfDirectory(atPath: root).filter { $0.hasPrefix("20") }.sorted()
        let queue = DispatchQueue(label: "x"), group = DispatchGroup()
        let all = Totals()
        // Two at a time: the machine is shared.
        let gate = DispatchSemaphore(value: 2)
        for d in days {
            gate.wait()
            DispatchQueue.global().async(group: group) {
                defer { gate.signal() }
                do {
                    let r = try self.day(URL(fileURLWithPath: root).appendingPathComponent(d))
                    queue.sync {
                        for (k, v) in r.counts { all.counts[k] = (all.counts[k] ?? Count()) + v }
                        all.missed += r.missed
                        print("REPLAY \(d) \(r.counts.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.text)" }.joined(separator: " | "))")
                    }
                } catch { queue.sync { all.problems.append("\(d): \(error)") } }
            }
        }
        group.wait()
        for (k, v) in all.counts.sorted(by: { $0.key < $1.key }) { print("REPLAY TOTAL \(k): \(v.text)") }
        all.missed.sorted().forEach { print("REPLAY MISS \($0)") }
        XCTAssertEqual(all.problems, [])
        XCTAssertEqual(all.counts["tornado-warned"]?.lower ?? 0, 0)
    }

    /// Every version of each warning, made from the original bulletins (the Mesonet's vtec_event). Its dated polygon feed
    /// (`sbw.geojson`) only has the first version of each.
    static func warningsFile(_ day: URL) -> URL {
        let all = day.appendingPathComponent("warnings.geojson")
        return FileManager.default.fileExists(atPath: all.path) ? all : day.appendingPathComponent("sbw.geojson")
    }

    private func json(_ u: URL) throws -> [[String: Any]] {
        try XCTUnwrap((JSONSerialization.jsonObject(with: Data(contentsOf: u)) as? [String: Any])?["features"] as? [[String: Any]])
    }

    private func day(_ dir: URL) throws -> (counts: [String: Count], missed: [String]) {
        let iso = ISO8601DateFormatter()
        func date(_ v: Any?) -> Date? { (v as? String).flatMap { iso.date(from: $0) } }
        let warnings: [WeatherAlert] = try json(Self.warningsFile(dir)).compactMap { f in
            guard let p = f["properties"] as? [String: Any], p["significance"] as? String == "W",
                  let event = ["TO": "Tornado Warning", "SV": "Severe Thunderstorm Warning", "FF": "Flash Flood Warning"][p["phenomena"] as? String ?? ""],
                  let polys = (f["geometry"] as? [String: Any])?["coordinates"] as? [[[[Double]]]] else { return nil }
            var a = WeatherAlert(id: p["link"] as? String ?? "", event: event)
            a.effective = date(p["polygon_begin"])
            a.ends = date(p["expire"])
            a.geometry = GeoShape(polygons: polys.compactMap { $0.first.map { r in GeoPolygon(outer: r.map { GeoPoint(lat: $0[1], lon: $0[0]) }) } })
            a.maxHailInches = Double("\(p["hailtag"] ?? "")")
            a.maxWindMPH = Double("\(p["windtag"] ?? "")").map(Int.init)
            a.tornadoDetection = ThreatBasis(tag: p["tornadotag"] as? String)
            a.thunderstormDamage = DamageTag(tag: p["damagetag"] as? String)
            return a
        }
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.timeZone = TimeZone(identifier: "UTC"); stamp.dateFormat = "yyyyMMddHHmm"
        var reports: [StormReport] = []
        for (i, f) in try json(dir.appendingPathComponent("lsr.geojson")).enumerated() {
            guard let p = f["properties"] as? [String: Any], let la = p["lat"] as? Double, let lo = p["lon"] as? Double, let t = date(p["valid"]),
                  let kind = ["H": ReportCategory.hail, "T": .tornado, "C": .funnelCloud, "G": .windGust, "D": .windDamage, "F": .flashFlood][p["type"] as? String ?? ""] else { continue }
            let mag = (p["magnitude"] as? Double) ?? (p["magnitude"] as? String).flatMap(Double.init)
            reports.append(StormReport(id: "\(i)", source: .nwsLSR, category: kind, typeText: "", magnitude: mag, unit: kind == .windGust ? "mph" : "inch",
                                       point: GeoPoint(lat: la, lon: lo), eventTime: t,
                                       releasedTime: (p["product_id"] as? String).flatMap { stamp.date(from: String($0.prefix(12))) } ?? t))
        }

        let files = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("20") && $0.hasSuffix(".json") }.sorted()
        var history = CoreHistory(), counts: [String: Count] = [:], missed: [String] = []
        for name in files {
            let scan = try CoreFeed.parse(Data(contentsOf: dir.appendingPathComponent(name)))
            history.add(scan)
            // Looked at 3 minutes after the scan, as in the app.
            let now = scan.time.addingTimeInterval(180)
            let active = warnings.filter { ($0.effective ?? .distantFuture) <= now && ($0.ends ?? .distantPast) > now }
            let known = reports.filter { ($0.releasedTime ?? $0.eventTime) <= now && now.timeIntervalSince($0.eventTime) < 3600 }
            // The nearest storm within 3 miles gets each report of the next 15 minutes.
            var hail: [String: Double] = [:], tornado: Set<String> = []
            for r in reports where r.eventTime >= scan.time && r.eventTime.timeIntervalSince(scan.time) <= 900 && (r.category == .hail || r.category == .tornado) {
                guard let c = scan.storms.filter({ Geo.distanceMiles($0.center, r.point) < 60 }).map({ ($0, $0.miles(to: r.point, at: r.eventTime)) }).min(by: { $0.1 < $1.1 }), c.1 <= 3 else { continue }
                if r.category == .hail { hail[c.0.id] = max(hail[c.0.id] ?? 0, r.magnitude ?? 0) } else { tornado.insert(c.0.id) }
            }
            for c in scan.storms where (36.0...49).contains(c.center.lat) && (-104.5 ... -89.5).contains(c.center.lon) {
                let shape = c.shape, near = active.filter { a in a.geometry.flatMap { $0.allPoints.first }.map { Geo.distanceMiles($0, c.center) < 120 } ?? false }
                func level(_ w: [WeatherAlert], _ rotationOnly: Bool = false) -> CoreVerdict {
                    // Close neighbors only, for speed. 3 PM, so darkness (which would raise every storm) doesn't hide a miss.
                    let next = scan.storms.filter { $0.id != c.id && abs($0.center.lat - c.center.lat) < 0.7 && abs($0.center.lon - c.center.lon) < 1 }
                    var s = CoreSituation(storm: c, trend: history.trend(c), others: next, trends: Dictionary(uniqueKeysWithValues: next.compactMap { o in history.trend(o).map { (o.id, $0) } }),
                                          now: now, warnings: w, warningsAsOf: now, reports: known, reportsAsOf: now, drive: Self.easyRoad)
                    s.online = true
                    return CoreVerdict(reasons: CoreVerdict.check(s).reasons.filter { !$0.id.hasPrefix("night") || $0.level == .stayOut })
                }
                let v = level(near)
                counts["all", default: Count()].add(v.level)
                let warned = near.contains { $0.event == "Tornado Warning" && $0.geometry.map { Geo.intersects($0, shape) } ?? false }
                if warned {
                    counts["tornado-warned", default: Count()].add(v.level)
                    // Would the radar numbers alone have caught it?
                    counts["tornado-warned, radar only", default: Count()].add(level([]).level)
                }
                if let h = hail[c.id], h >= 1.75 {
                    counts["hail 1.75+ in 15 min", default: Count()].add(v.level)
                    counts["hail 1.75+, no warnings", default: Count()].add(level([]).level)
                    if v.level == .lower { missed.append("\(name) storm \(c.id): \(h) in hail, estimate \(c.mesh ?? -1), chance \(c.probHail ?? -1)%") }
                }
                if tornado.contains(c.id) { counts["tornado in 15 min", default: Count()].add(v.level) }
                if v.level == .lower, let h = hail[c.id] { counts["lower but hail \(h >= 1 ? "1 in or more" : "under 1 in")", default: Count()].add(.lower) }
            }
        }
        return (counts, missed)
    }
}
