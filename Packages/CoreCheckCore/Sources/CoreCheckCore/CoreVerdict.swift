import Foundation
import StormRadioCore
import MapToolsCore

/// Everything the verdict looks at. Nil means it couldn't be checked, which raises the risk and never lowers it.
public struct CoreSituation: Sendable {
    public var storm: CoreStorm
    public var trend: CoreTrend?
    /// Other storms in the same download, and how they changed (by number).
    public var others: [CoreStorm]
    public var trends: [String: CoreTrend]
    /// The storm isn't in the newest radar data any more.
    public var gone = false
    public var now: Date
    /// The last download worked.
    public var online: Bool
    /// Tornado, severe thunderstorm and flash flood warnings, and when they were downloaded.
    public var warnings: [WeatherAlert]?
    public var warningsAsOf: Date?
    /// Storm reports of the last hour or more, and when they were downloaded.
    public var reports: [StormReport]?
    public var reportsAsOf: Date?
    /// The road you're on, or why it couldn't be checked.
    public var drive: CoreDrive?
    public var driveProblem: String?

    public init(storm: CoreStorm, trend: CoreTrend? = nil, others: [CoreStorm] = [], trends: [String: CoreTrend] = [:], now: Date, online: Bool = true, warnings: [WeatherAlert]? = nil,
                warningsAsOf: Date? = nil, reports: [StormReport]? = nil, reportsAsOf: Date? = nil, drive: CoreDrive? = nil, driveProblem: String? = nil) {
        self.storm = storm
        self.trend = trend
        self.others = others
        self.trends = trends
        self.now = now
        self.online = online
        self.warnings = warnings
        self.warningsAsOf = warningsAsOf
        self.reports = reports
        self.reportsAsOf = reportsAsOf
        self.drive = drive
        self.driveProblem = driveProblem
    }
}

/// How risky driving into this core looks. It never says safe, and never says go.
public struct CoreVerdict: Hashable, Sendable {
    public enum Level: Int, Codable, Comparable, Sendable {
        case lower = 0, high, stayOut
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

        public var title: String {
            switch self {
            case .lower: return "Lower risk, not safe"
            case .high: return "High risk"
            case .stayOut: return "Stay out"
            }
        }
    }

    public struct Reason: Hashable, Sendable, Identifiable {
        public enum Kind: String, Hashable, Sendable {
            /// Something the storm does.
            case storm
            /// The way through.
            case road
            /// Missing or old data.
            case data
        }
        public var id: String
        public var level: Level
        public var kind: Kind
        public var text: String
        /// For the voice: "a tornado warning".
        public var spoken: String
    }

    public var level: Level
    /// Worst first.
    public var reasons: [Reason]

    /// Always shown with "Lower risk".
    public static let lowerNote = "This isn't a green light. Hail can grow quickly, and even 1 inch hail can crack glass. Rain and hail can hide a tornado."
    public static let always = "Radar estimates only. It can't see what's under the storm. You decide, and turning around is always fine."

    public init(reasons: [Reason]) {
        self.reasons = reasons.sorted { ($0.level.rawValue, $1.id) > ($1.level.rawValue, $0.id) }
        level = reasons.map(\.level).max() ?? .lower
    }

    // MARK: -

    public static func check(_ s: CoreSituation, limits: CoreLimits = CoreCheckSettings.defaults.limits) -> CoreVerdict {
        var out: [Reason] = []
        func add(_ level: Level, _ kind: Reason.Kind, _ id: String, _ text: String, spoken: String? = nil) {
            if !out.contains(where: { $0.id == id && $0.level >= level }) {
                out.removeAll { $0.id == id }
                out.append(Reason(id: id, level: level, kind: kind, text: text, spoken: spoken ?? text))
            }
        }
        let storm = s.storm, now = s.now

        // Data.
        let age = storm.age(now: now)
        if age > limits.oldMinutes * 60 || age < -120 {
            add(.stayOut, .data, "data.old", age < 0 ? "The radar data's time doesn't match this device's clock." : "The radar data is \(Int(age / 60)) minutes old. A storm can change completely in that time.",
                spoken: "the radar data is too old to trust")
        }
        if !s.online { add(.stayOut, .data, "data.signal", "No signal: the last download failed.", spoken: "there's no signal for new radar data") }

        if s.gone { add(.stayOut, .data, "data.gone", "This storm is gone from the newest radar data. It may have merged with another storm, split, or died.", spoken: "it's gone from the radar data") }
        if s.warnings == nil || s.warningsAsOf.map({ now.timeIntervalSince($0) > limits.oldMinutes * 60 }) ?? true {
            add(.stayOut, .data, "data.warnings", "Warnings couldn't be checked in the last \(Int(limits.oldMinutes)) minutes. There may be a tornado warning.",
                spoken: "warnings couldn't be checked")
        }
        if s.reports == nil || s.reportsAsOf.map({ now.timeIntervalSince($0) > 15 * 60 }) ?? true {
            add(.high, .data, "reports", "Storm reports couldn't be checked.", spoken: "storm reports couldn't be checked")
        }

        let warnings = (s.warnings ?? []).filter { ($0.endTime ?? .distantFuture) > now && $0.messageType != "Cancel" }
        for a in warnings where a.geometry == nil && Self.couldBeHere(a, storm) {
            switch a.event {
            case "Tornado Warning": add(.stayOut, .data, "tornado.area", "A tornado warning came without its area. It could be for this storm.", spoken: "a tornado warning came without its area, so it could be this storm")
            case "Severe Thunderstorm Warning", "Flash Flood Warning":
                add(.high, .data, "warning.area", "A \(a.event.lowercased()) came without its area, so it can't be told if it's for this storm.", spoken: "a warning's area isn't known")
            default: break
            }
        }

        // The storm itself.
        for r in stormReasons(storm, trend: s.trend, warnings: warnings, reports: s.reports ?? [], now: now, limits: limits) { add(r.level, r.kind, r.id, r.text, spoken: r.spoken) }

        /// Your road: to the core, through it and to the way out past it.
        let path = s.drive?.line ?? []
        func nearPath(_ g: GeoShape?, _ miles: Double) -> Bool { g.map { g in path.contains { (Geo.distance(from: $0.point, to: g)?.miles ?? .infinity) <= miles } } ?? false }
        // Warned areas on or by your road, whatever storm they're for.
        for a in warnings {
            switch a.event {
            case "Tornado Warning" where nearPath(a.geometry, 5):
                add(.stayOut, .storm, "tornado.path", "Tornado warning within 5 miles of your road.", spoken: "there's a tornado warning by your road")
            case "Severe Thunderstorm Warning" where nearPath(a.geometry, CoreLimits.nextTo):
                let bad = severe(a, limits).filter { $0.level == .stayOut }
                for r in bad { add(.stayOut, .storm, "\(r.id).path", "On or by your road: " + r.text, spoken: "a warning by your road " + r.spoken.replacingOccurrences(of: "its warning ", with: "").replacingOccurrences(of: "it is warned for", with: "is for")) }
                if bad.isEmpty { add(.high, .storm, "severe.path", "Severe thunderstorm warning on or by your road.", spoken: "there's a severe thunderstorm warning by your road") }
            case "Flash Flood Warning" where nearPath(a.geometry, 0.5):
                add(.stayOut, .storm, "flood", "Flash flood warning on your road. Water on the road can be impossible to see in the rain.", spoken: "there's a flash flood warning on your road")
            default: break
            }
        }
        // Other storms on or by your road count the same. Without a road, the ones next to this storm do.
        for o in s.others where o.id != storm.id {
            let close: Bool
            if path.isEmpty { close = Geo.distanceMiles(o.center, storm.center) <= 60 && o.outline.contains { storm.miles(to: $0, at: storm.time) <= 5 } }
            else { close = path.contains { o.miles(to: $0.point, at: now.addingTimeInterval($0.seconds)) <= CoreLimits.nextTo } }
            guard close else { continue }
            let by = path.isEmpty ? "next to this one" : "on or by your road"
            let r = CoreVerdict(reasons: stormReasons(o, trend: s.trends[o.id], warnings: warnings, reports: s.reports ?? [], now: now, limits: limits)).reasons
            for x in r where x.level == .stayOut {
                add(.stayOut, x.kind, "next.\(x.id)", "Another storm \(by): " + x.text, spoken: named(x.spoken, path.isEmpty ? "a storm next to it" : "another storm by your road"))
            }
            if let x = r.first, x.level == .high {
                add(.high, x.kind, "next.some", "Another storm is \(by): " + r.prefix(2).map(\.text).joined(separator: " "), spoken: "another storm is \(by)")
            }
        }

        // Dark.
        let dark = isDark(now, at: storm.center)
        if dark, out.contains(where: { x in x.kind == .storm && ["rotation", "tornado", "report.tornado"].contains { x.id.hasPrefix($0) || x.id.hasPrefix("next.\($0)") } }) {
            add(.stayOut, .storm, "night", "It's dark, with signs of rotation: you wouldn't see a tornado.", spoken: "it's dark and it shows rotation")
        } else if dark {
            add(limits.neverAtNight ? .stayOut : .high, .storm, "night", limits.neverAtNight ? "It's dark (your setting: stay out of every core at night)." : "It's dark: you can't see what's in the rain.",
                spoken: "it's dark")
        }

        road(s, limits, add)
        return CoreVerdict(reasons: out)
    }

    /// The same words with the storm in them: "it has a tornado warning" → "this storm has a tornado warning".
    static func named(_ t: String, _ who: String) -> String {
        if t.hasPrefix("it ") { return who + t.dropFirst(2) }
        if t.hasPrefix("its ") {
            let w = t.dropFirst(4).split(separator: " ", maxSplits: 1).map(String.init)
            if w.count == 2 { return "the \(w[0]) \(w[0] == "warning" ? "on" : "in") \(who) \(w[1])" }
        }
        if t.hasSuffix(" with it") { return t.dropLast(2) + who }
        return t + (t.hasSuffix("reported") ? " with " : " in ") + who
    }

    /// A warning without its area counts for every storm unless its states are known to be somewhere else.
    static func couldBeHere(_ a: WeatherAlert, _ storm: CoreStorm) -> Bool {
        let known: Set = ["ND", "SD", "NE", "MN", "IA", "KS"], states = Set(a.ugc.map { String($0.prefix(2)) })
        guard !states.isEmpty, states.isSubset(of: known) else { return true }
        return !states.isDisjoint(with: StateBoxes.near(storm.center, miles: 30))
    }

    /// What a severe thunderstorm warning says.
    private static func severe(_ a: WeatherAlert, _ limits: CoreLimits) -> [Reason] {
        var out = [Reason(id: "severe", level: .high, kind: .storm, text: "Severe thunderstorm warning on this storm.", spoken: "it has a severe thunderstorm warning")]
        func out_(_ id: String, _ text: String, _ spoken: String) { out.append(Reason(id: id, level: .stayOut, kind: .storm, text: text, spoken: spoken)) }
        if a.tornadoDetection != .unknown { out_("tornado.possible", "Its warning says a tornado is possible.", "its warning says a tornado is possible") }
        if let h = a.maxHailInches, h >= limits.hail { out_("hail.warned", "Its warning says hail up to \(HailWords.inches(h)).", "it is warned for \(Spoken.inches(h)) hail") }
        if let w = a.maxWindMPH, Double(w) >= limits.wind { out_("wind.warned", "Its warning says wind up to \(w) mph.", "it is warned for \(w) mile per hour wind") }
        if a.thunderstormDamage >= .destructive { out_("destructive", "Its warning is tagged destructive.", "its warning says destructive") }
        return out
    }

    /// Everything about one storm itself: the same for the one you're checking and the ones by your road.
    static func stormReasons(_ storm: CoreStorm, trend: CoreTrend?, warnings: [WeatherAlert], reports: [StormReport], now: Date, limits: CoreLimits) -> [Reason] {
        var out: [Reason] = []
        func add(_ level: Level, _ kind: Reason.Kind, _ id: String, _ text: String, spoken: String) {
            if !out.contains(where: { $0.id == id && $0.level >= level }) {
                out.removeAll { $0.id == id }
                out.append(Reason(id: id, level: level, kind: kind, text: text, spoken: spoken))
            }
        }

        // Warnings. A storm "has" a warning when any part of it, where it is now or was scanned, is in the warned area.
        let here = GeoShape(ring: storm.moved(to: now).outline)
        for a in warnings where a.geometry.map({ Geo.intersects($0, here) || Geo.intersects($0, storm.shape) }) ?? false {
            switch a.event {
            case "Tornado Warning": add(.stayOut, .storm, "tornado", "Tornado warning on this storm.", spoken: "it has a tornado warning")
            case "Severe Thunderstorm Warning": severe(a, limits).forEach { add($0.level, $0.kind, $0.id, $0.text, spoken: $0.spoken) }
            case "Flash Flood Warning": add(.stayOut, .storm, "flood", "Flash flood warning here. Water on the road can be impossible to see in the rain.", spoken: "it has a flash flood warning")
            default: break
            }
        }

        // Rotation.
        let turning = rotation(storm, limits)
        if turning.level == .stayOut { add(.stayOut, .storm, "rotation", turning.text, spoken: "it shows signs of rotation") }
        else if turning.level == .high { add(.high, .storm, "rotation", turning.text, spoken: "it shows some rotation") }
        if storm.lowShear == nil || storm.lowShear98 == nil || storm.probTor == nil {
            add(.high, .data, "unknown.rotation", "Rotation isn't in the radar data.", spoken: "rotation couldn't be checked")
        }
        if let b = storm.beamKft, b < CoreLimits.highBeam {} else {
            add(.high, .data, "beam", storm.beamKft.map { "The radar only sees this storm above about \(Int($0.rounded())),000 feet. It can't see rotation near the ground." }
                ?? "How low the radar can see in this storm isn't in the data.", spoken: "the radar may not see low in it")
        }

        // Hail.
        if let m = storm.mesh {
            let could = HailWords.couldBe(m)
            if m >= limits.hail { add(.stayOut, .storm, "hail", "Estimated hail \(HailWords.estimate(m)).", spoken: "radar estimates \(Spoken.inches(HailWords.round(m))) hail") }
            else if let g = trend?.hailAhead(from: m), g.inches >= limits.hail {
                add(.stayOut, .storm, "hail.growing", "Hail is growing quickly: up \(HailWords.inches(g.up)) in \(Int(g.minutes.rounded())) minutes, toward \(HailWords.inches(limits.hail)) or more.",
                    spoken: "its hail is growing quickly")
            }
            if m >= CoreLimits.someHail { add(.high, .storm, "hail", "Estimated hail \(HailWords.estimate(m)).", spoken: "hail could be \(Spoken.inches(HailWords.round(could)))") }
        } else { add(.high, .data, "hail", "Hail size isn't in the radar data.", spoken: "hail size couldn't be checked") }
        if let p = storm.probHail { if p >= CoreLimits.someHailPercent { add(.high, .storm, "hail.chance", "\(Int(p.rounded()))% chance of severe hail (1 inch or bigger).", spoken: "severe hail is possible") } }
        else { add(.high, .data, "hail.chance", "The chance of severe hail isn't in the radar data.", spoken: "the hail chance couldn't be checked") }
        if (storm.vil ?? 0) >= CoreLimits.someVIL || (storm.top50AboveFreezing ?? 0) >= CoreLimits.someTop {
            add(.high, .storm, "deep", "A tall, heavy core: it can hold more hail than the estimate shows.", spoken: "it has a tall, heavy core")
        }
        if storm.echoTop50 == nil || storm.top50AboveFreezing == nil || storm.vil == nil {
            add(.high, .data, "tops", "The core's height isn't in the radar data.", spoken: "the core's height couldn't be checked")
        }
        if trend?.hail == nil || trend?.lateHail == nil || trend?.core == nil {
            add(.high, .data, "trend", "Too new, or not enough earlier scans, to see if it's growing.", spoken: "its trend isn't known")
        }
        switch trend?.core {
        case .growing?: add(.high, .storm, "core", "The core is growing.", spoken: "its core is growing")
        case .collapsing?: add(.high, .storm, "core", "The core is collapsing: strong wind and hail may be reaching the ground.", spoken: "its core is collapsing, with strong wind and hail likely")
        default: break
        }

        // Wind.
        if let p = storm.probWind {
            if p >= CoreLimits.windPercent { add(.stayOut, .storm, "wind", "\(Int(p.rounded()))% chance of severe wind.", spoken: "destructive wind is likely") }
            else if p >= CoreLimits.someWindPercent { add(.high, .storm, "wind", "\(Int(p.rounded()))% chance of severe wind (58 mph or more).", spoken: "severe wind is possible") }
        } else { add(.high, .data, "wind", "The chance of severe wind isn't in the radar data.", spoken: "wind couldn't be checked") }

        // What people reported.
        for r in Self.reports(reports, on: storm, now: now) {
            switch r.report.category {
            case .tornado, .funnelCloud, .wallCloud:
                add(.stayOut, .storm, "report.tornado", "\(r.text).", spoken: "a \(r.report.category.label.lowercased()) was reported with it")
            case .hail:
                let h = r.report.magnitude ?? 0
                if h >= limits.hail { add(.stayOut, .storm, "report.hail", "\(r.text).", spoken: "\(Spoken.inches(h)) hail was reported") }
                else if h >= CoreLimits.someHail || r.report.magnitude == nil { add(.high, .storm, "report.hail", "\(r.text).", spoken: "hail was reported") }
            case .windGust, .windDamage:
                let v = r.report.magnitude.map { r.report.unit?.lowercased().hasPrefix("k") == true ? $0 * Geo.mphPerKnot : $0 } ?? 0
                add(v >= limits.wind ? .stayOut : .high, .storm, "report.wind", "\(r.text).", spoken: "wind was reported with it")
            case .flashFlood: add(.stayOut, .storm, "report.flood", "\(r.text).", spoken: "flash flooding was reported")
            default: break
            }
        }
        return out
    }

    /// The way through.
    private static func road(_ s: CoreSituation, _ limits: CoreLimits, _ add: (Level, Reason.Kind, String, String, String?) -> Void) {
        guard let d = s.drive else {
            add(.high, .road, "road", "The way through wasn't checked. " + (s.driveProblem ?? ""), "the road through it wasn't checked")
            return
        }
        if d.hook != nil || d.side == .right {
            add(.stayOut, .road, "side", d.side == .right ? "Your road goes in from its right side, where the inflow and hook usually are."
                : "Your road goes through its back right side, where the hook and any tornado usually are.", "your road goes through its hook or inflow side")
        }
        if d.side == .unknown || s.storm.tracked.motion != .moving {
            add(.high, .data, "motion", "The storm's motion isn't known or it's nearly parked, so its sides and your time inside aren't either.", "its motion isn't known")
        }
        guard d.meeting != .misses else {
            add(.high, .road, "road", d.stopsAt == nil ? "The road you're on doesn't meet this core in the next half hour, so a way through wasn't checked."
                : "The road you're on stops or turns off before this core, so a way through wasn't checked.", "your road doesn't meet it")
            return
        }
        if let b = d.blocked { add(.stayOut, .road, "closed", "\(b.what), \(RouteWords.miles(b.at.miles)) ahead. There's no way through.", "the road through it is blocked") }
        func miles(_ k: [RoadSurface]) -> Double { k.reduce(0) { $0 + (d.surfaces[$1] ?? 0) } }
        let dirt = miles([.dirt, .minmaint, .trail]), gravel = miles([.gravel]), unknown = miles([.unknown])
        if dirt > 0.05 { add(.stayOut, .road, "surface", "\(RouteWords.miles(dirt)) of dirt road: it turns to mud in the rain.", "the road through it is dirt") }
        else if gravel > 0.05 { add(limits.pavedOnly ? .stayOut : .high, .road, "surface", "\(RouteWords.miles(gravel)) of gravel road.", "the road through it is gravel") }
        else if unknown > 0.05 { add(.high, .road, "surface", "\(RouteWords.miles(unknown)) where the road surface isn't known.", "the road surface isn't known") }
        if d.endsInCore { add(.stayOut, .road, "ends", "The road you're on ends or turns off inside the core.", "the road ends inside it") }
        if d.before == nil, d.after == nil { add(.stayOut, .road, "exits", "No way out found on either side of the core that stays clear of its hook side and other storms.", "there's no way out on either side") }
        else if d.before == nil || d.after == nil {
            add(.high, .road, "exits", (d.after == nil ? "No way out found past the core" : "No way out found before the core") + " that stays clear of its hook side and other storms.", "there's only one way out")
        }
        for t in d.reported { add(.high, .road, "reported.\(t)", "Reported on or near your road: \(t).", "there's a report on the road through it") }
        for g in d.gaps { add(.high, .data, "gap.\(g)", g, "some road conditions couldn't be checked") }
    }

    static func rotation(_ c: CoreStorm, _ limits: CoreLimits) -> (level: Level, text: String) {
        let p = c.probTor ?? 0, s = c.lowShear ?? 0, s98 = c.lowShear98 ?? 0
        if p >= limits.tornado || s >= CoreLimits.shear || s98 >= CoreLimits.shear98 {
            return (.stayOut, "Signs of rotation: \(Int(p.rounded()))% chance of a tornado, \(s >= CoreLimits.shear || s98 >= CoreLimits.shear98 ? "strong" : "some") turning low in the storm.")
        }
        if p >= CoreLimits.someTornado || s >= CoreLimits.someShear || s98 >= CoreLimits.someShear98 { return (.high, "Weak signs of rotation: \(Int(p.rounded()))% chance of a tornado.") }
        return (.lower, "")
    }

    /// Dark enough that a tornado can't be seen: from 20 minutes after sunset to 20 before sunrise.
    public static func isDark(_ now: Date, at p: GeoPoint) -> Bool {
        let utc = TimeZone(identifier: "UTC")!
        // The day the sun rises and sets on at this longitude can differ from the UTC day: check the days around it.
        for back in [-1.0, 0, 1] {
            let d = SunTimes.day(now.addingTimeInterval(back * 86400), at: p, timeZone: utc)
            guard let up = d.sunrise, let down = d.sunset else { continue }
            if now >= up.addingTimeInterval(-1200), now <= down.addingTimeInterval(1200) { return false }
        }
        return true
    }

    // MARK: Reports

    public struct Near: Hashable, Sendable {
        public var report: StormReport
        /// "2 in hail reported 12 min ago (3 E Ames)"
        public var text: String
    }

    /// Reports from the last 45 minutes that this storm was over (within 3 miles) at the time, newest first.
    public static func reports(_ all: [StormReport], on storm: CoreStorm, now: Date) -> [Near] {
        all.filter { r in
            let age = now.timeIntervalSince(r.eventTime)
            return age >= -300 && age <= 45 * 60 && storm.miles(to: r.point, at: r.eventTime) <= 3
        }.sorted { $0.eventTime > $1.eventTime }.map { r in
            var what = r.category.label
            if r.category == .hail { what = r.magnitude.map { "\(HailWords.inches($0)) hail" } ?? "Hail" }
            if r.category == .windGust, let m = r.magnitude { what = "\(Int(m.rounded())) \(r.unit ?? "mph") wind" }
            return Near(report: r, text: "\(what) reported \(RouteWords.ago(now.timeIntervalSince(r.eventTime)))" + (r.place.map { " (\($0))" } ?? ""))
        }
    }
}
