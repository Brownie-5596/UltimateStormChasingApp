import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StormRadioCore

public enum HazardFeedError: Error, LocalizedError, Equatable {
    /// The answer isn't what this feed normally looks like.
    case notTheFeed(String)
    /// The feed answered with nothing in it, which it never does when it works.
    case empty(String)
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .notTheFeed(let f): return "\(f) sent something unexpected."
        case .empty(let f): return "\(f) sent an empty list."
        case .http(let code): return "The server answered with error \(code)."
        }
    }
}

/// Lenient JSON reading.
enum J {
    static func object(_ data: Data, _ feed: String) throws -> [String: Any] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw HazardFeedError.notTheFeed(feed) }
        return o
    }

    static func features(_ data: Data, _ feed: String) throws -> [[String: Any]] {
        guard let f = try object(data, feed)["features"] as? [[String: Any]] else { throw HazardFeedError.notTheFeed(feed) }
        return f
    }

    static func num(_ v: Any?) -> Double? {
        if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil } }
        if let n = v as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        return nil
    }

    /// Text, or nil for null, "", "None" and "N/A".
    static func text(_ v: Any?) -> String? {
        let s: String
        if let t = v as? String { s = t } else if let n = v as? NSNumber { s = n.stringValue } else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || ["none", "n/a", "null"].contains(t.lowercased()) ? nil : t
    }

    /// Milliseconds since 1970.
    static func millis(_ v: Any?) -> Date? {
        guard let n = num(v), n > 1_000_000_000_000, n < 4_000_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: n / 1000)
    }

    /// Seconds since 1970.
    static func seconds(_ v: Any?) -> Date? {
        guard let n = num(v), n > 1_000_000_000, n < 4_000_000_000 else { return nil }
        return Date(timeIntervalSince1970: n)
    }

    /// "2026-12-22T17:40:59.937" (no zone) in the given time zone.
    static func local(_ v: Any?, zone: String) -> Date? {
        guard let s = v as? String, s.count >= 19 else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: zone)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return f.date(from: String(s.prefix(19)))
    }

    // MARK: Geometry

    static func position(_ v: Any?) -> GeoPoint? {
        guard let a = v as? [Any], a.count >= 2, let lon = num(a[0]), let lat = num(a[1]),
              abs(lat) <= 90, abs(lon) <= 180, lat != 0 || lon != 0 else { return nil }
        return GeoPoint(lat: lat, lon: lon)
    }

    /// A line: a list of positions, or Google's encoded text (the Castle Rock sites).
    static func line(_ v: Any?) -> [GeoPoint] {
        if let s = v as? String { return EncodedLine.decode(s) }
        return (v as? [Any])?.compactMap(position) ?? []
    }

    static func geometry(_ g: Any?) -> (lines: [[GeoPoint]], areas: [GeoPolygon], point: GeoPoint?) {
        guard let g = g as? [String: Any], let type = g["type"] as? String else { return ([], [], nil) }
        let c = g["coordinates"]
        func polygon(_ rings: Any?) -> GeoPolygon? {
            let r = ((rings as? [Any]) ?? []).map(line).filter { $0.count >= 3 }
            return r.first.map { GeoPolygon(outer: $0, holes: Array(r.dropFirst())) }
        }
        switch type {
        case "Point": return ([], [], position(c))
        case "MultiPoint": return ([], [], line(c).first)
        case "LineString":
            let l = line(c)
            return (l.count >= 2 ? [l] : [], [], nil)
        case "MultiLineString": return (((c as? [Any]) ?? []).map(line).filter { $0.count >= 2 }, [], nil)
        case "Polygon": return ([], [polygon(c)].compactMap { $0 }, nil)
        case "MultiPolygon": return ([], ((c as? [Any]) ?? []).compactMap(polygon), nil)
        default: return ([], [], nil)
        }
    }
}

enum EncodedLine {
    /// Google's encoded polyline (5 decimals), but longitude first like GeoJSON: that's how the 511 sites send it.
    static func decode(_ s: String) -> [GeoPoint] {
        let b = Array(s.utf8)
        var i = 0, lon = 0, lat = 0
        var out: [GeoPoint] = []
        func next() -> Int? {
            var result = 0, shift = 0
            while i < b.count {
                let v = Int(b[i]) - 63
                i += 1
                guard v >= 0, shift < 40 else { return nil }
                result |= (v & 31) << shift
                shift += 5
                if v < 32 { return result & 1 == 1 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }
        while i < b.count {
            guard let x = next(), let y = next() else { break }
            lon += x
            lat += y
            let p = GeoPoint(lat: Double(lat) / 1e5, lon: Double(lon) / 1e5)
            guard abs(p.lat) <= 90, abs(p.lon) <= 180 else { return [] }
            out.append(p)
        }
        return out
    }
}

public enum LineTools {
    /// Fewer points, never more than `miles` off the original line (Douglas-Peucker).
    public static func simplify(_ line: [GeoPoint], miles: Double = 0.012) -> [GeoPoint] {
        guard line.count > 2 else { return line }
        let pts = line.map { Geo.project($0, origin: line[0]) }
        var keep = [Bool](repeating: false, count: line.count)
        keep[0] = true
        keep[line.count - 1] = true
        var stack = [(0, line.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b - a > 1 else { continue }
            var worst = 0.0, at = a
            for i in (a + 1)..<b {
                let d = distance(pts[i], pts[a], pts[b]).miles
                if d > worst { worst = d; at = i }
            }
            if worst > miles {
                keep[at] = true
                stack.append((a, at))
                stack.append((at, b))
            }
        }
        return zip(line, keep).filter(\.1).map(\.0)
    }

    /// Do two segments cross, or come within `miles` of each other?
    static func close(_ a: Geo.LocalXY, _ b: Geo.LocalXY, _ c: Geo.LocalXY, _ d: Geo.LocalXY, miles: Double) -> Bool {
        func side(_ p: Geo.LocalXY, _ q: Geo.LocalXY, _ r: Geo.LocalXY) -> Double { (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x) }
        if side(a, b, c) * side(a, b, d) < 0, side(c, d, a) * side(c, d, b) < 0 { return true }
        return min(distance(a, c, d).miles, distance(b, c, d).miles, distance(c, a, b).miles, distance(d, a, b).miles) <= miles
    }

    /// Miles from a spot to the nearest of some lines.
    static func distance(from p: GeoPoint, to lines: [[GeoPoint]]) -> Double {
        var best = Double.infinity
        for l in lines {
            let q = l.map { Geo.project($0, origin: p) }
            for (a, b) in zip(q, q.dropFirst()) { best = min(best, distance(Geo.LocalXY(x: 0, y: 0), a, b).miles) }
        }
        return best
    }

    /// Miles from `p` to the segment a–b, and how far along it (0…1) the nearest spot is.
    static func distance(_ p: Geo.LocalXY, _ a: Geo.LocalXY, _ b: Geo.LocalXY) -> (miles: Double, t: Double) {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = dx * dx + dy * dy
        let t = len < 1e-12 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len))
        let x = a.x + t * dx - p.x, y = a.y + t * dy - p.y
        return ((x * x + y * y).squareRoot(), t)
    }
}

// MARK: - Downloads

public struct HazardReply: Sendable {
    public var data: Data
    /// The server's Last-Modified.
    public var modified: Date?

    public init(data: Data, modified: Date? = nil) {
        self.data = data
        self.modified = modified
    }
}

public protocol HazardFetching: Sendable {
    /// GET, or POST when there's a JSON body.
    func fetch(_ url: URL, json body: Data?) async throws -> HazardReply
}

public extension HazardFetching {
    func fetch(_ url: URL) async throws -> HazardReply { try await fetch(url, json: nil) }
}

/// Downloads with "only if it changed" for the big files (North Dakota's road file is 860 KB each time otherwise).
public final class HazardFetcher: HazardFetching, @unchecked Sendable {
    private let session: URLSession
    private let lock = NSLock()
    private var kept: [URL: (etag: String, reply: HazardReply, at: Date)] = [:]

    public init(timeout: TimeInterval = 25) {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = timeout
        c.timeoutIntervalForResource = timeout * 2
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        session = URLSession(configuration: c)
    }

    private func saved(_ url: URL) -> (etag: String, reply: HazardReply, at: Date)? {
        lock.lock(); defer { lock.unlock() }
        return kept[url]
    }

    private func save(_ url: URL, _ etag: String, _ reply: HazardReply) {
        lock.lock(); defer { lock.unlock() }
        kept[url] = (etag, reply, Date())
    }

    public func fetch(_ url: URL, json body: Data?) async throws -> HazardReply {
        var req = URLRequest(url: url)
        // A generic name: nothing about the owner goes to outside services.
        req.setValue("Mozilla/5.0 (compatible; StormMap/1.0)", forHTTPHeaderField: "User-Agent")
        let old = body == nil ? saved(url) : nil
        // The road shapes hardly ever change, but the server says they do every few minutes (735 KB each time).
        if let old, url == SouthDakota.segmentsURL, Date().timeIntervalSince(old.at) < 86400 { return old.reply }
        if let old, !old.etag.isEmpty { req.setValue(old.etag, forHTTPHeaderField: "If-None-Match") }
        if let body {
            req.httpMethod = "POST"
            req.httpBody = body
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let request = req
        let (data, http): (Data, HTTPURLResponse?) = try await withCheckedThrowingContinuation { cont in
            session.dataTask(with: request) { data, resp, err in
                if let err { cont.resume(throwing: err) } else { cont.resume(returning: (data ?? Data(), resp as? HTTPURLResponse)) }
            }.resume()
        }
        let status = http?.statusCode ?? 200
        if status == 304, let old { save(url, old.etag, old.reply); return old.reply }
        guard (200..<300).contains(status) else { throw HazardFeedError.http(status) }
        let reply = HazardReply(data: data, modified: Self.httpDate(http?.value(forHTTPHeaderField: "Last-Modified")))
        if body == nil, data.count > 200_000 {
            let etag = http?.value(forHTTPHeaderField: "ETag") ?? ""
            if !etag.isEmpty || url == SouthDakota.segmentsURL { save(url, etag, reply) }
        }
        return reply
    }

    /// "Wed, 23 Dec 2026 01:35:09 GMT"
    public static func httpDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: s)
    }
}
