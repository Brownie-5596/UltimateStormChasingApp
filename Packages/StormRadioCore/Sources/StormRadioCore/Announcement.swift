import Foundation

public enum AnnouncementCategory: String, Codable, CaseIterable, Sendable {
    case warning      // new NWS alert
    case update       // change / cancellation / expiration of an alert
    case location     // you entered / left a warning
    case path         // storm heading your way
    case report       // storm report
    case md           // SPC mesoscale discussion
    case watch        // SPC watch issuance
    case outlook      // SPC convective outlook
    case afd          // area forecast discussion
    case summary      // on-demand / startup summaries
    case system       // app status messages
    // Spec 12 (Radio additions) hook: new announcement types. Appended so older feeds and settings still decode.
    case stormTrack       // radar storm cell headed your way (radar estimate, not an NWS warning)
    case blowingSnow      // ground blizzard / blowing snow near you or on your route
    case stormInitiation  // first storm going up near your target
    case lightning        // close lightning
    case driving          // driving alerts from the map (railroad crossing, pavement ends, deer zone...)
    case fatigue          // fatigue reminders from the chase log
    case localReport      // urgent local reports (Feed › Local)

    public var label: String {
        switch self {
        case .warning: return "Alerts"
        case .update: return "Updates"
        case .location: return "Entered / left"
        case .path: return "In path"
        case .report: return "Reports"
        case .md: return "Meso discussions"
        case .watch: return "SPC watches"
        case .outlook: return "Outlooks"
        case .afd: return "AFDs"
        case .summary: return "Summaries"
        case .system: return "System"
        case .stormTrack: return "Storm tracks"
        case .blowingSnow: return "Ground blizzard"
        case .stormInitiation: return "First storm"
        case .lightning: return "Close lightning"
        case .driving: return "Driving alerts"
        case .fatigue: return "Fatigue"
        case .localReport: return "Local reports"
        }
    }
}

/// One thing the radio wants to tell you.
public struct Announcement: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var date: Date
    public var category: AnnouncementCategory
    public var title: String
    public var spokenText: String
    /// Longer text for the feed detail page (product text, report remarks...).
    public var detailText: String
    public var mode: AnnounceMode
    public var tone: ToneID
    public var priority: Int
    public var canInterrupt: Bool
    public var notify: Bool
    public var link: URL?
    public var eventKey: String?
    /// The NWS event / report type, used for icons and colors.
    public var kind: String?
    public var point: GeoPoint?

    public init(id: String = UUID().uuidString, date: Date, category: AnnouncementCategory, title: String, spokenText: String,
                detailText: String = "", mode: AnnounceMode = .speak, tone: ToneID = .none, priority: Int = 5, canInterrupt: Bool = false,
                notify: Bool = true, link: URL? = nil, eventKey: String? = nil, kind: String? = nil, point: GeoPoint? = nil) {
        self.id = id
        self.date = date
        self.category = category
        self.title = title
        self.spokenText = spokenText
        self.detailText = detailText
        self.mode = mode
        self.tone = tone
        self.priority = priority
        self.canInterrupt = canInterrupt
        self.notify = notify
        self.link = link
        self.eventKey = eventKey
        self.kind = kind
        self.point = point
    }
}

// MARK: - Order in the queue

public extension Announcement {
    /// Spec 27 (core check): a message of this kind never delays anything about an N W S alert.
    static let coreCheckKind = "Core check"

    /// It lets N W S alerts go first, whatever the priorities say, and stops talking when one comes in.
    var givesWay: Bool { kind == Self.coreCheckKind }
    /// About an N W S warning, watch or other alert: new, changed, ending, or you entering or leaving it.
    var isAboutAlert: Bool { [.warning, .update, .location, .path].contains(category) }

    /// Where `new` goes in the queue: after everything of the same or higher priority.
    static func place(of new: Announcement, in queue: [Announcement]) -> Int {
        // Alerts go before a message that gives way; that one goes after every alert.
        if new.isAboutAlert, let i = queue.firstIndex(where: { $0.priority < new.priority || $0.givesWay }) { return i }
        let i = queue.firstIndex { $0.priority < new.priority } ?? queue.endIndex
        guard new.givesWay, let last = queue.lastIndex(where: \.isAboutAlert) else { return i }
        return max(i, last + 1)
    }
}

// MARK: - Update / lifecycle wording

public extension AlertPhraser {
    /// "the severe thunderstorm warning 6 miles northeast"
    func reference(_ a: WeatherAlert, _ ctx: AlertContext) -> String {
        let name = eventName(a)
        if let d = distanceFragment(a, ctx, short: true) { return "the \(name) \(d)" }
        if let first = a.areaNames.first { return "the \(name) for \(first)" }
        return "the \(name)"
    }

    func clock(_ d: Date, _ ctx: AlertContext) -> String {
        Spoken.clock(d, use24Hour: options.use24Hour, sayAMPM: options.sayAMPM, timeZone: ctx.timeZone)
    }

    /// The start time when it hasn't begun yet (winter warnings are issued hours ahead).
    func startsLater(_ a: WeatherAlert, _ ctx: AlertContext) -> Date? {
        guard let s = a.onset, s.timeIntervalSince(ctx.now) > 15 * 60, a.endTime.map({ s < $0 }) ?? true else { return nil }
        return s
    }

    /// A time with its day when it's more than 3 hours off and not today: "6:00 AM Thursday", "midnight tonight".
    func dayClock(_ d: Date, _ ctx: AlertContext, sayAMPM: Bool = false) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = ctx.timeZone
        // Always with AM or PM when there's a day: "6:00 Thursday" could be either.
        func time(_ ampm: Bool) -> String { Spoken.clock(d, use24Hour: options.use24Hour, sayAMPM: ampm, timeZone: ctx.timeZone) }
        let ahead = d.timeIntervalSince(ctx.now)
        guard ahead > 180 * 60, !cal.isDate(d, inSameDayAs: ctx.now) else { return time(sayAMPM || options.sayAMPM) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = ctx.timeZone
        if ahead > 6 * 86_400 {
            f.dateFormat = "MMMM d"
            return "\(time(true)) on \(f.string(from: d))"
        }
        f.dateFormat = "EEEE"
        let t = cal.dateComponents([.hour, .minute], from: d)
        if t.hour == 0 && t.minute == 0 {
            // "Midnight" belongs to the night before it.
            let evening = d.addingTimeInterval(-3600)
            return cal.isDate(evening, inSameDayAs: ctx.now) ? "midnight tonight" : "midnight \(f.string(from: evening)) night"
        }
        return "\(time(true)) \(f.string(from: d))"
    }

    /// ", reported by trained weather spotters" when the SOURCE names someone.
    func reportedBy(_ a: WeatherAlert) -> String {
        guard let src = a.source, src.kind == .reporter, let who = src.who else { return "" }
        return ", reported by \(who)"
    }

    func changeSentence(_ c: AlertChange, _ a: WeatherAlert, _ ctx: AlertContext) -> String? {
        func size(_ h: Double) -> String { Spoken.hail(h, style: options.hailStyle).replacingOccurrences(of: " hail", with: "") }
        switch c {
        case .extended(let to): return "It has been extended until \(dayClock(to, ctx))"
        case .shortened(let to): return "It now ends at \(dayClock(to, ctx))"
        case .hail(let from, let to, let basis):
            guard let t = to else { return "Hail is no longer mentioned" }
            let observed = basis == .observed ? ", now observed\(reportedBy(a))" : ""
            guard let f = from else {
                return basis == .observed ? "Now observed \(hailPhrase(t))\(reportedBy(a))"
                                          : "Now \(basis == .radarIndicated ? "radar indicated " : "")\(hailPhrase(t))"
            }
            return "Hail size \(t > f ? "increased" : "lowered") to \(size(t))\(observed)"
        case .hailBasis: return "Hail has now been observed\(reportedBy(a))"
        case .wind(let from, let to, let basis):
            guard let t = to else { return "Damaging winds are no longer mentioned" }
            let observed = basis == .observed ? ", now observed\(reportedBy(a))" : ""
            guard let f = from else {
                return basis == .observed ? "Now observed \(Spoken.windAdjective(t)) wind gusts\(reportedBy(a))"
                                          : "Now \(basis == .radarIndicated ? "radar indicated " : "")\(Spoken.windAdjective(t)) wind gusts"
            }
            return "Wind gusts \(t > f ? "increased" : "lowered") to \(t) miles per hour\(observed)"
        case .windBasis: return "Damaging winds have now been observed\(reportedBy(a))"
        case .tornado(let from, let to):
            let lower = AlertChange.tornadoRank(from) > AlertChange.tornadoRank(to)
            switch to {
            case .observed:
                if a.source?.kind == .radarConfirmed { return "The tornado is now radar confirmed" }
                return "The tornado is now confirmed\(reportedBy(a))"
            case .radarConfirmed: return "The tornado is now radar confirmed"
            case .radarIndicated, .radarAndGauge:
                return lower ? "The tornado is no longer confirmed. It is now radar indicated" : "Now a radar indicated tornado"
            case .possible:
                return lower ? "The tornado threat was lowered to possible" : "A tornado is now possible"
            case .unknown: return "A tornado is no longer mentioned"
            }
        case .damage(let from, let to):
            if a.event == "Tornado Warning" {
                // Tornado damage tags are said as PDS / emergency.
                if from == .catastrophic && to == .considerable { return "The tornado emergency has ended. It remains a particularly dangerous situation" }
                if from == .catastrophic { return "The tornado emergency has ended" }
                if from == .considerable && to < from { return "It is no longer a particularly dangerous situation" }
                return nil // raising is said by "This is now a particularly dangerous situation / tornado emergency"
            }
            if to == .none || to == .base { return "The \(from.spoken) damage threat was removed" }
            return to > from ? "The damage threat was raised to \(to.spoken)" : "The damage threat was lowered to \(to.spoken)"
        case .becamePDS: return "This is now a particularly dangerous situation"
        case .becameEmergency:
            if a.isTornadoEmergency { return "This is now a tornado emergency" + (a.emergencyArea.map { " for \($0)" } ?? "") }
            if a.isFlashFloodEmergency { return "This is now a flash flood emergency" + (a.emergencyArea.map { " for \($0)" } ?? "") }
            return "This is now an emergency"
        case .areaReduced(let pct):
            return "Its area was reduced by about \(pct) percent"
        case .areaExpanded: return "Its area was expanded"
        case .areasAdded(let names): return "It now also includes \(Spoken.list(Array(names.prefix(options.maxCounties))))"
        case .areasRemoved(let names): return "It no longer includes \(Spoken.list(Array(names.prefix(options.maxCounties))))"
        }
    }

    /// Lead-in for re-reading a warning that got worse: "Update on the tornado warning 5 miles west. The tornado is now
    /// confirmed, reported by the public." Empty for an emergency, which leads with "Tornado emergency for ...!" itself.
    func updateLead(_ a: WeatherAlert, changes: [AlertChange], _ ctx: AlertContext) -> String? {
        if changes.contains(.becameEmergency) { return nil }
        let said = changes.filter { c in
            switch c {
            case .becamePDS: return options.pdsStyle == .spelledOut ? false : true // spelled-out PDS opens the warning itself
            case .damage: return !changes.contains(.becamePDS)
            default: return true
            }
        }
        return Spoken.joinSentences(["Update on \(reference(a, ctx))"] + said.sorted { $0.importance > $1.importance }.compactMap { changeSentence($0, a, ctx) })
    }

    /// Compact message for a warning that got worse: what changed, where the storm is now, the path and the expiration.
    /// "Update on the tornado warning 10 miles southwest. The tornado is now radar confirmed. At 9:17 PM, a confirmed
    /// tornado was located 5 miles southeast of Hominy, moving northeast at 40 miles per hour. It expires in 28 minutes, at 9:45."
    func escalationText(_ a: WeatherAlert, changes: [AlertChange], _ ctx: AlertContext) -> String {
        var s: [String] = []
        if let pre = prefixSentence(a), options.pdsStyle == .spelledOut || a.isEmergency { s.append(pre) }
        if let lead = updateLead(a, changes: changes, ctx) { s.append(lead) }
        if let sit = situationFragment(a) { s.append(sit) } else if let st = stormFragment(a, ctx) { s.append(st) }
        if let p = pathFragment(ctx) { s.append(p) }
        if let e = shortExpires(a, ctx) { s.append(e) }
        return Spoken.joinSentences(s)
    }

    /// "Southeastern Pawnee County" from "THE TORNADO WARNING FOR SOUTHEASTERN PAWNEE COUNTY IS CANCELLED".
    func cancelledArea(_ headline: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "FOR (.+?) (?:IS|ARE|HAS BEEN|HAVE BEEN|WILL BE) CANCEL", options: [.caseInsensitive]),
              let m = re.firstMatch(in: headline, range: NSRange(headline.startIndex..., in: headline)),
              let r = Range(m.range(at: 1), in: headline) else { return nil }
        return Spoken.titleCaseArea(String(headline[r]).replacingOccurrences(of: "...", with: ", "))
    }

    func shortExpires(_ a: WeatherAlert, _ ctx: AlertContext) -> String? {
        guard let end = a.endTime else { return nil }
        let mins = Spoken.minutesBetween(ctx.now, end)
        guard mins > 0 else { return nil }
        if let start = startsLater(a, ctx) { return "It is in effect from \(dayClock(start, ctx, sayAMPM: true)) until \(dayClock(end, ctx, sayAMPM: true))" }
        if mins > 180 { return "It remains in effect until \(dayClock(end, ctx))" }
        return "It expires in \(Spoken.duration(minutes: mins)), at \(clock(end, ctx))"
    }

    func updateText(_ a: WeatherAlert, changes: [AlertChange], _ ctx: AlertContext) -> String {
        var s = ["Update on \(reference(a, ctx))"]
        s += changes.sorted { $0.importance > $1.importance }.compactMap { changeSentence($0, a, ctx) }
        if !changes.contains(where: { if case .extended = $0 { return true }; return false }), let e = shortExpires(a, ctx) { s.append(e) }
        return Spoken.joinSentences(s)
    }

    func firstSentence(_ text: String) -> String? {
        let paras = text.components(separatedBy: "\n\n").map(WeatherAlert.unwrap).filter { !$0.isEmpty }
        guard let p = paras.first(where: { !$0.hasPrefix("*") && $0.count > 20 }) else { return nil }
        if let dot = p.firstIndex(of: ".") { return String(p[...dot]) }
        return p
    }

    func cancelText(_ a: WeatherAlert, cancel: WeatherAlert, includeReason: Bool, _ ctx: AlertContext) -> String {
        var s = ["\(Spoken.capitalizeFirst(reference(a, ctx))) has been cancelled"]
        if includeReason, let r = firstSentence(cancel.description) { s.append(r) }
        return Spoken.joinSentences(s)
    }

    func partialCancelText(_ a: WeatherAlert, cancel: WeatherAlert, changes: [AlertChange], _ ctx: AlertContext) -> String {
        var s: [String] = []
        if let h = cancel.nwsHeadline, let area = cancelledArea(h) {
            s.append("Part of \(reference(a, ctx)) was cancelled, for \(area)")
        } else if let h = cancel.nwsHeadline {
            s.append("Part of \(reference(a, ctx)) was cancelled. \(Spoken.sentenceCase(h))")
        } else {
            s.append("Part of \(reference(a, ctx)) was cancelled")
        }
        s += changes.filter { if case .areaReduced = $0 { return false }; return true }.compactMap { changeSentence($0, a, ctx) }
        if let e = shortExpires(a, ctx) { s.append(e.replacingOccurrences(of: "It expires", with: "The rest expires")) }
        return Spoken.joinSentences(s)
    }

    func expiredText(_ a: WeatherAlert, message: WeatherAlert?, _ ctx: AlertContext) -> String {
        if let end = a.endTime, end.timeIntervalSince(ctx.now) > 60 {
            return Spoken.joinSentences(["\(Spoken.capitalizeFirst(reference(a, ctx))) will be allowed to expire at \(dayClock(end, ctx))"])
        }
        return Spoken.joinSentences(["\(Spoken.capitalizeFirst(reference(a, ctx))) has expired"])
    }

    /// "The winter storm warning over your location has been upgraded to a blizzard warning."
    func upgradedText(_ a: WeatherAlert, toEvent: String, _ ctx: AlertContext) -> String {
        let to = toEvent.isEmpty ? "" : " to \(Spoken.article(for: toEvent)) \(toEvent.lowercased())"
        return Spoken.joinSentences(["\(Spoken.capitalizeFirst(reference(a, ctx))) has been upgraded\(to)"])
    }

    func endedText(_ a: WeatherAlert, _ ctx: AlertContext) -> String {
        Spoken.joinSentences(["\(Spoken.capitalizeFirst(reference(a, ctx))) is no longer in effect"])
    }

    func enteredText(_ a: WeatherAlert, details: Bool, _ ctx: AlertContext) -> String {
        let adj = tagAdjective(a)
        let noun = [adj, eventName(a)].compactMap { $0 }.joined(separator: " ")
        var s: [String] = []
        if let pre = prefixSentence(a) { s.append(pre) }
        s.append("You have entered \(Spoken.article(for: noun)) \(noun)")
        if details {
            if let t = threatsFragment(a) { s.append(t) } else if let h = hazardFragment(a) { s.append(h) }
            if let e = expiresFragment(a, ctx) { s.append(e) }
        }
        return Spoken.joinSentences(s)
    }

    func leftText(_ a: WeatherAlert, _ ctx: AlertContext) -> String {
        Spoken.joinSentences(["You have left the \(eventName(a))"])
    }

    func pathText(_ a: WeatherAlert, path: PathResult, _ ctx: AlertContext) -> String {
        var desc: String
        switch a.event {
        case "Tornado Warning": desc = "the tornado warned storm"
        case "Severe Thunderstorm Warning":
            var threats: [String] = []
            if let w = a.maxWindMPH { threats.append("\(w) mile per hour winds") }
            if let h = a.maxHailInches { threats.append(Spoken.hail(h, style: options.hailStyle)) }
            desc = "the severe thunderstorm" + (threats.isEmpty ? "" : " with \(Spoken.list(threats))")
        default: desc = "the storm in the \(eventName(a))"
        }
        if let adj = tagAdjective(a) { desc = desc.replacingOccurrences(of: "the ", with: "the \(adj) ", options: .anchored) }
        var s: [String] = []
        if let pre = prefixSentence(a) { s.append(pre) }
        s.append("You are in the path of \(desc)")
        if let eta = path.etaMinutes {
            if eta < 2.5 {
                s.append("It is arriving now")
            } else {
                var arr = "Arrival in about \(Spoken.duration(minutes: max(1, Int(eta.rounded()))))"
                if let t = path.arrival { arr += ", around \(clock(t, ctx))" }
                s.append(arr)
                // Describe the part of the storm that is coming at you (not the nearest point of a long line).
                if let m = a.motion {
                    let miles = eta * m.speedMPH / 60
                    let what = m.points.count > 1 ? "The approaching part of the line" : "The storm"
                    s.append("\(what) is about \(Spoken.distance(miles)) to the \(Compass.name(for: m.fromDegrees, style: options.compass)), \(motionPhrase(m))")
                }
            }
        }
        return Spoken.joinSentences(s)
    }
}
