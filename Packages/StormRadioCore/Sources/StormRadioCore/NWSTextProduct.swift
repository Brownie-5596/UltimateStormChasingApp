import Foundation

/// Parses raw NWS text warnings (TOR, SVR, SVS, FFW, FFS, SPS, SMW...) into `WeatherAlert`s, one per VTEC segment.
///
/// Used to replay past events (from the Iowa Environmental Mesonet text archive) through the radio, and as a
/// way to test wording against real high-end warnings (PDS, emergencies, destructive storms).
public enum NWSTextProduct {
    /// Splits an archive dump (products separated by the SOH control character) into individual products.
    public static func split(_ dump: String) -> [String] {
        dump.components(separatedBy: "\u{01}").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.count > 40 }
    }

    static let eventNames: [String: String] = [
        "TO.W": "Tornado Warning", "SV.W": "Severe Thunderstorm Warning", "FF.W": "Flash Flood Warning",
        "EW.W": "Extreme Wind Warning", "SQ.W": "Snow Squall Warning", "DS.W": "Dust Storm Warning",
        "MA.W": "Special Marine Warning", "TO.A": "Tornado Watch", "SV.A": "Severe Thunderstorm Watch",
        "FA.W": "Flood Warning", "FA.Y": "Flood Advisory", "FF.A": "Flash Flood Watch", "FL.W": "Flood Warning",
        "FL.Y": "Flood Advisory", "FA.A": "Flood Watch", "FL.A": "Flood Watch",
        "WI.Y": "Wind Advisory", "HW.W": "High Wind Warning", "HW.A": "High Wind Watch", "LW.Y": "Lake Wind Advisory",
        "FG.Y": "Dense Fog Advisory", "SM.Y": "Dense Smoke Advisory", "DU.Y": "Blowing Dust Advisory", "DU.W": "Blowing Dust Warning",
        "WS.W": "Winter Storm Warning", "WS.A": "Winter Storm Watch", "WW.Y": "Winter Weather Advisory", "BZ.W": "Blizzard Warning",
        "IS.W": "Ice Storm Warning", "LE.W": "Lake Effect Snow Warning", "WC.Y": "Cold Weather Advisory", "WC.W": "Extreme Cold Warning",
        "WC.A": "Extreme Cold Watch", "EC.W": "Extreme Cold Warning", "EC.A": "Extreme Cold Watch", "FZ.W": "Freeze Warning",
        "FZ.A": "Freeze Watch", "FR.Y": "Frost Advisory", "HZ.W": "Hard Freeze Warning", "HZ.A": "Hard Freeze Watch",
        "HT.Y": "Heat Advisory", "EH.W": "Extreme Heat Warning", "EH.A": "Extreme Heat Watch", "XH.W": "Extreme Heat Warning",
        "XH.A": "Extreme Heat Watch", "FW.W": "Red Flag Warning", "FW.A": "Fire Weather Watch", "CF.W": "Coastal Flood Warning",
        "CF.Y": "Coastal Flood Advisory", "CF.A": "Coastal Flood Watch",
    ]

    static let months = ["JAN": 1, "FEB": 2, "MAR": 3, "APR": 4, "MAY": 5, "JUN": 6, "JUL": 7, "AUG": 8, "SEP": 9, "OCT": 10, "NOV": 11, "DEC": 12]

    static func regex(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p, options: [.anchorsMatchLines]) }

    static func firstMatch(_ re: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    /// Product issuance time from the WMO header (day/hour/minute UTC) plus the year/month of the local date line.
    static func issueTime(_ text: String) -> Date? {
        guard let wmo = firstMatch(regex("^[A-Z]{4}\\d{2} [A-Z]{4} (\\d{2})(\\d{2})(\\d{2})"), text),
              let day = Int(wmo[1]), let hour = Int(wmo[2]), let minute = Int(wmo[3]) else { return nil }
        var year = Calendar(identifier: .gregorian).component(.year, from: Date())
        var month = 1
        if let mnd = firstMatch(regex("^\\d{3,4} [AP]M [A-Z]{2,5} [A-Za-z]{3} ([A-Za-z]{3}) (\\d{1,2}) (\\d{4})\\s*$"), text) {
            month = months[mnd[1].uppercased()] ?? 1
            year = Int(mnd[3]) ?? year
            // The UTC day can be the first of the next month while the local date is still the last day of this one.
            if let localDay = Int(mnd[2]), day < localDay - 1 {
                month += 1
                if month > 12 { month = 1; year += 1 }
            }
        }
        var c = DateComponents()
        c.timeZone = TimeZone(identifier: "UTC")
        c.year = year; c.month = month; c.day = day; c.hour = hour; c.minute = minute
        return Calendar(identifier: .gregorian).date(from: c)
    }

    /// Expands UGC strings like "OKC113-147-070315-" or "KSZ001>005-" into codes.
    static func expandUGC(_ lines: [String]) -> [String] {
        let joined = lines.joined()
        var out: [String] = []
        var prefix = ""
        for tok in joined.split(separator: "-").map(String.init) where !tok.isEmpty {
            if tok.count == 6, tok.allSatisfy({ $0.isNumber }) { continue } // expiration ddhhmm
            var t = tok
            if t.count >= 6, t.prefix(2).allSatisfy({ $0.isLetter }), "CZ".contains(t[t.index(t.startIndex, offsetBy: 2)]) {
                prefix = String(t.prefix(3))
                t = String(t.dropFirst(3))
            }
            guard !prefix.isEmpty else { continue }
            if let r = t.range(of: ">"), let a = Int(t[..<r.lowerBound]), let b = Int(t[r.upperBound...]), b >= a, b - a < 400 {
                for n in a...b { out.append(prefix + String(format: "%03d", n)) }
            } else if let n = Int(t) {
                out.append(prefix + String(format: "%03d", n))
            }
        }
        return out
    }

    /// "LAT...LON 3419 9691 3421 9705 ..." (lat*100, lon*100 west) -> points.
    static func polygon(_ block: String) -> [GeoPoint] {
        let nums = block.split(whereSeparator: { $0 == " " || $0 == "\n" }).compactMap { Int($0) }
        var pts: [GeoPoint] = []
        var i = 0
        while i + 1 < nums.count {
            let lat = Double(nums[i]) / 100
            var lon = Double(nums[i + 1]) / 100
            if lon < 50 { lon += 100 }
            pts.append(GeoPoint(lat: lat, lon: -lon))
            i += 2
        }
        return pts
    }

    static func cleanTag(_ v: String) -> String {
        v.trimmingCharacters(in: .whitespaces)
    }

    /// Parses one text product into alerts (one per VTEC segment; SPS without VTEC gives one alert).
    public static func parse(_ text: String) -> [WeatherAlert] {
        let t = text.replacingOccurrences(of: "\r", with: "")
        guard let issued = issueTime(t) else { return [] }
        let awips = firstMatch(regex("^[A-Z]{4}\\d{2} [A-Z]{4} \\d{6}.*\\n([A-Z0-9]{4,6})\\s*$"), t)?[1] ?? ""
        let office = firstMatch(regex("^National Weather Service (.+)$"), t)?[1].trimmingCharacters(in: .whitespaces) ?? ""
        let productName = firstMatch(regex("^(Tornado Warning|Severe Thunderstorm Warning|Severe Weather Statement|Flash Flood Warning|Flash Flood Statement|Special Weather Statement|Special Marine Warning|Marine Weather Statement|Extreme Wind Warning|Snow Squall Warning|Dust Storm Warning)\\s*$"), t)?[1]

        let segments = t.components(separatedBy: "\n$$")
        var alerts: [WeatherAlert] = []
        let vtecRe = regex("/[OTEX]\\.[A-Z]{3}\\.[A-Z]{4}\\.[A-Z]{2}\\.[A-Z]\\.\\d{4}\\.\\d{6}T\\d{4}Z-\\d{6}T\\d{4}Z/")
        for (idx, seg) in segments.enumerated() {
            let lines = seg.components(separatedBy: "\n")
            let vtecs = vtecRe.matches(in: seg, range: NSRange(seg.startIndex..., in: seg)).compactMap { m in
                Range(m.range, in: seg).flatMap { VTEC.parse(String(seg[$0])) }
            }
            let isSPS = productName == "Special Weather Statement" || awips.hasPrefix("SPS")
            if vtecs.isEmpty && !isSPS { continue }

            // UGC lines.
            var ugcLines: [String] = []
            var ugcEnd = 0
            for (i, l) in lines.enumerated() {
                let s = l.trimmingCharacters(in: .whitespaces)
                if s.range(of: "^[A-Z]{2}[CZ][0-9A-Z>\\-]*-$", options: .regularExpression) != nil, s.count >= 7 {
                    ugcLines.append(s)
                    ugcEnd = i
                } else if !ugcLines.isEmpty {
                    break
                }
            }
            if ugcLines.isEmpty && vtecs.isEmpty { continue }
            let ugc = expandUGC(ugcLines)

            // Area names: the line(s) after the VTEC/UGC ending with "-", e.g. "Osage OK-Washington OK-".
            var areaNames: [String] = []
            let afterUGC = lines.dropFirst(ugcEnd + 1)
            for l in afterUGC {
                let s = l.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("/") { continue }
                if s.hasSuffix("-") && !s.contains("...") {
                    areaNames += s.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    continue
                }
                if !areaNames.isEmpty || s.isEmpty { break }
            }
            let areaDesc = areaNames.map { name -> String in
                // "Osage OK" -> "Osage, OK"
                if let sp = name.lastIndex(of: " "), name.distance(from: sp, to: name.endIndex) == 3 {
                    return name[..<sp] + ", " + name[name.index(after: sp)...]
                }
                return name
            }.joined(separator: "; ")

            // Headlines: "...TEXT..." blocks (may wrap).
            var headlines: [String] = []
            var hbuf: String?
            for l in lines {
                let s = l.trimmingCharacters(in: .whitespaces)
                if hbuf == nil, s.hasPrefix("..."), !s.hasPrefix("...."), s.count > 6 {
                    hbuf = s
                    if s.hasSuffix("...") && s.count > 6 { headlines.append(hbuf!); hbuf = nil }
                } else if let h = hbuf {
                    hbuf = h + " " + s
                    if s.hasSuffix("...") || s.isEmpty { headlines.append(hbuf!); hbuf = nil }
                }
            }
            let cleanedHeadlines = headlines.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }

            // Body: from "The National Weather Service ..." or the first "At ..." paragraph to "&&" / "LAT...LON".
            var body = seg
            if let r = body.range(of: "The National Weather Service in ") ?? body.range(of: "* At ") ?? body.range(of: "\nAt ") {
                body = String(body[r.lowerBound...])
            } else if let last = headlines.last, let r = body.range(of: last.components(separatedBy: " ").last ?? "") {
                body = String(body[r.upperBound...])
            }
            for stop in ["\n&&", "\nLAT...LON", "\nTIME...MOT...LOC"] {
                if let r = body.range(of: stop) { body = String(body[..<r.lowerBound]) }
            }
            var description = body
            var instruction: String?
            if let r = body.range(of: "PRECAUTIONARY/PREPAREDNESS ACTIONS...") {
                description = String(body[..<r.lowerBound])
                instruction = String(body[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            description = description.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
                .replacingOccurrences(of: "\n* ", with: "\n").trimmingCharacters(in: CharacterSet(charactersIn: "* \n"))

            let ev = vtecs.first(where: { $0.action != .upg }) ?? vtecs.first
            let eventName: String
            if let v = ev, let n = eventNames["\(v.phenomena).\(v.significance)"] { eventName = n }
            else { eventName = isSPS ? "Special Weather Statement" : (productName ?? "Unknown") }

            var a = WeatherAlert(id: "\(awips)-\(WxDate.isoString(issued))-\(idx)", event: eventName)
            a.vtec = vtecs
            a.sent = issued
            a.effective = issued
            a.onset = ev?.begin ?? issued
            a.ends = ev?.end
            a.expires = ev?.end ?? issued.addingTimeInterval(3600)
            a.messageType = ev?.action == .new ? "Alert" : (ev?.action == .can ? "Cancel" : "Update")
            a.senderName = office.isEmpty ? "" : "NWS \(office)"
            a.headline = productName
            a.nwsHeadline = cleanedHeadlines.first
            a.description = description
            a.instruction = instruction
            a.areaDesc = areaDesc
            a.ugc = ugc
            a.awipsID = awips

            // Polygon, motion and impact-based tags after "&&".
            if let r = seg.range(of: "LAT...LON") {
                var block = String(seg[r.upperBound...])
                if let e = block.range(of: "TIME...MOT...LOC") { block = String(block[..<e.lowerBound]) }
                if let e = block.range(of: "\n\n") { block = String(block[..<e.lowerBound]) }
                let pts = polygon(block)
                if pts.count >= 3 { a.geometry = GeoShape(ring: pts) }
            }
            if let m = firstMatch(regex("^TIME\\.\\.\\.MOT\\.\\.\\.LOC (\\d{2})(\\d{2})Z (\\d{1,3})DEG (\\d{1,3})KT ((?:\\d{4,5} ?)+)"), seg),
               let hh = Int(m[1]), let mm = Int(m[2]), let deg = Double(m[3]), let kt = Double(m[4]) {
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = TimeZone(identifier: "UTC")!
                var time = cal.date(bySettingHour: hh, minute: mm, second: 0, of: issued) ?? issued
                if time.timeIntervalSince(issued) > 12 * 3600 { time = time.addingTimeInterval(-86400) }
                if issued.timeIntervalSince(time) > 12 * 3600 { time = time.addingTimeInterval(86400) }
                let pts = polygon(m[5])
                if !pts.isEmpty { a.motion = StormMotion(time: time, fromDegrees: deg, speedKnots: kt, points: pts) }
            }
            func tag(_ name: String) -> String? {
                firstMatch(regex("^\(name)\\.\\.\\.(.+)$"), seg).map { cleanTag($0[1]) }
            }
            a.tornadoDetection = ThreatBasis(tag: tag("TORNADO"))
            a.tornadoDamage = DamageTag(tag: tag("TORNADO DAMAGE THREAT"))
            a.thunderstormDamage = DamageTag(tag: tag("THUNDERSTORM DAMAGE THREAT"))
            a.hailBasis = ThreatBasis(tag: tag("HAIL THREAT"))
            a.windBasis = ThreatBasis(tag: tag("WIND THREAT"))
            a.flashFloodDetection = ThreatBasis(tag: tag("FLASH FLOOD"))
            a.flashFloodDamage = DamageTag(tag: tag("FLASH FLOOD DAMAGE THREAT"))
            a.waterspoutDetection = ThreatBasis(tag: tag("WATERSPOUT"))
            a.maxHailInches = NWSAlertParser.parseHail((tag("MAX HAIL SIZE") ?? tag("HAIL"))?.replacingOccurrences(of: "IN", with: ""))
            a.maxWindMPH = NWSAlertParser.parseWind(tag("MAX WIND GUST") ?? tag("WIND"))
            alerts.append(a)
        }
        return alerts
    }
}

/// Turns a list of past alert messages into what the NWS "active alerts" feed would have shown over time.
public enum EventReplay {
    public struct Step {
        public var time: Date
        /// The messages issued at this time (for display).
        public var issued: [WeatherAlert]
        /// Everything that would have been active right then.
        public var active: [WeatherAlert]
    }

    public static func steps(_ messages: [WeatherAlert]) -> [Step] {
        let sorted = messages.filter { $0.sent != nil }.sorted { $0.sent! < $1.sent! }
        var byTime: [(Date, [WeatherAlert])] = []
        for m in sorted {
            if let last = byTime.last, abs(last.0.timeIntervalSince(m.sent!)) < 1 { byTime[byTime.count - 1].1.append(m) }
            else { byTime.append((m.sent!, [m])) }
        }
        // Latest messages per event (all segments of that event's latest product).
        var current: [String: [WeatherAlert]] = [:]
        var steps: [Step] = []
        for (time, msgs) in byTime {
            var touched: [String: [WeatherAlert]] = [:]
            for m in msgs { touched[AlertTracker.key(m), default: []].append(m) }
            for (k, v) in touched { current[k] = v }
            var active: [WeatherAlert] = []
            for (k, v) in current {
                let fresh = touched[k] != nil
                for m in v {
                    let ending = m.primaryVTEC?.action.isEnding ?? false
                    if ending && !fresh { continue }                       // cancel/expire messages show only when issued
                    if let end = m.endTime, end < time, !fresh { continue } // expired events drop out
                    active.append(m)
                }
            }
            steps.append(Step(time: time, issued: msgs, active: active))
            // After this step, keep only the ongoing parts of each event.
            for (k, v) in current {
                let ongoing = v.filter { !($0.primaryVTEC?.action.isEnding ?? false) }
                current[k] = ongoing.isEmpty ? nil : ongoing
            }
        }
        return steps
    }
}

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Fetches past NWS text products from the Iowa Environmental Mesonet AFOS archive.
public enum IEMArchive {
    public static func url(pil: String, start: Date, end: Date) -> URL {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        var c = URLComponents(string: "https://mesonet.agron.iastate.edu/cgi-bin/afos/retrieve.py")!
        c.queryItems = [
            URLQueryItem(name: "pil", value: pil), URLQueryItem(name: "fmt", value: "text"), URLQueryItem(name: "limit", value: "9999"),
            URLQueryItem(name: "sdate", value: f.string(from: start)), URLQueryItem(name: "edate", value: f.string(from: end.addingTimeInterval(86400))),
        ]
        return c.url!
    }

    /// Product texts for the given AFOS ids (e.g. "TORTSA", "SVSTSA") between two times.
    public static func fetch(pils: [String], start: Date, end: Date, fetcher: HTTPFetching = URLSessionFetcher()) async throws -> [String] {
        var out: [String] = []
        for pil in pils {
            let data = try await fetcher.get(url(pil: pil, start: start, end: end), headers: ["User-Agent": "StormRadio/1.0 (event replay)"])
            out += NWSTextProduct.split(String(decoding: data, as: UTF8.self))
        }
        return out
    }
}

/// Notable past events that can be replayed through the radio to hear what your settings would have said.
public struct PastEvent: Identifiable, Sendable {
    public var id: String { name }
    public var name: String
    public var summary: String
    public var pils: [String]
    public var start: Date
    public var end: Date
    /// Where to "listen" from.
    public var location: GeoPoint
    public var placeName: String
    public var timeZone: String

    public static let all: [PastEvent] = [
        PastEvent(name: "Barnsdall / Bartlesville, OK", summary: "May 6, 2024 — tornado emergency, PDS, radar confirmed tornado",
                  pils: ["TORTSA", "SVSTSA"], start: WxDate.iso("2024-05-07T01:30:00Z")!, end: WxDate.iso("2024-05-07T03:30:00Z")!,
                  location: GeoPoint(lat: 36.7473, lon: -95.9808), placeName: "Bartlesville", timeZone: "America/Chicago"),
        PastEvent(name: "Sulphur, OK", summary: "April 27, 2024 — night PDS tornadoes in the Arbuckles",
                  pils: ["TOROUN", "SVSOUN"], start: WxDate.iso("2024-04-28T03:00:00Z")!, end: WxDate.iso("2024-04-28T05:00:00Z")!,
                  location: GeoPoint(lat: 34.5087, lon: -96.9681), placeName: "Sulphur", timeZone: "America/Chicago"),
        PastEvent(name: "Greenfield, IA", summary: "May 21, 2024 — PDS tornado, radar confirmed",
                  pils: ["TORDMX", "SVSDMX"], start: WxDate.iso("2024-05-21T19:00:00Z")!, end: WxDate.iso("2024-05-21T21:00:00Z")!,
                  location: GeoPoint(lat: 41.305, lon: -94.461), placeName: "Greenfield", timeZone: "America/Chicago"),
        PastEvent(name: "Rolling Fork, MS", summary: "March 24, 2023 — night tornadoes in the Delta",
                  pils: ["TORJAN", "SVSJAN"], start: WxDate.iso("2023-03-25T00:30:00Z")!, end: WxDate.iso("2023-03-25T02:30:00Z")!,
                  location: GeoPoint(lat: 32.906, lon: -90.878), placeName: "Rolling Fork", timeZone: "America/Chicago"),
        PastEvent(name: "Altus, OK", summary: "May 23, 2024 — destructive baseball hail and a PDS tornado",
                  pils: ["SVROUN", "SVSOUN", "TOROUN"], start: WxDate.iso("2024-05-24T00:30:00Z")!, end: WxDate.iso("2024-05-24T02:30:00Z")!,
                  location: GeoPoint(lat: 34.638, lon: -99.334), placeName: "Altus", timeZone: "America/Chicago"),
        PastEvent(name: "Dallas, TX", summary: "May 28, 2024 — destructive 80 mph winds at sunrise",
                  pils: ["SVRFWD", "SVSFWD", "TORFWD"], start: WxDate.iso("2024-05-28T10:00:00Z")!, end: WxDate.iso("2024-05-28T12:30:00Z")!,
                  location: GeoPoint(lat: 32.7767, lon: -96.797), placeName: "Dallas", timeZone: "America/Chicago"),
    ]
}
