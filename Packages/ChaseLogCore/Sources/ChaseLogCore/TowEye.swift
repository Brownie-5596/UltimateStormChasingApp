import Foundation

/// Reads RFC 4180 CSV (quoted fields, doubled quotes, line breaks inside quotes; CRLF or LF).
public enum CSVReader {
    public static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.unicodeScalars)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 } else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": row.append(field); field = ""
                case "\r": break
                case "\n":
                    row.append(field); field = ""
                    rows.append(row); row = []
                default: field.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    /// Rows as dictionaries keyed by the header row.
    public static func records(_ text: String) -> [[String: String]] {
        let all = rows(text)
        guard let header = all.first?.map({ $0.trimmingCharacters(in: .whitespaces) }) else { return [] }
        return all.dropFirst().map { r in
            var d: [String: String] = [:]
            for (i, h) in header.enumerated() { d[h] = i < r.count ? r[i] : "" }
            return d
        }
    }
}

/// Spec 21: can the stuck vehicle's tow eye (or hooks) be used to pull it out? From its owner's manual.
public enum TowEyeVerdict: String, CaseIterable, Sendable {
    /// The manual allows using the eye or hook to free a stuck vehicle.
    case pullOK = "pull_ok"
    /// The vehicle has rated recovery hooks: use them, not a screw-in eye.
    case frameHooks = "frame_hooks"
    /// The manual says the eye is only for towing or a flatbed, or not for snow, mud, sand or a ditch.
    case towOnly = "tow_only"
    /// No eye and no hooks.
    case noPoint = "no_point"
    /// The manual is silent (or wasn't found).
    case notStated = "not_stated"

    /// How the app should color it.
    public enum Tone: Sendable { case go, stop, caution }

    /// Lenient: an empty or unknown value means "the manual doesn't say".
    public init(csv: String) {
        let t = csv.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_")
        self = TowEyeVerdict(rawValue: t) ?? .notStated
    }

    /// The big line at the top of a result.
    public var title: String {
        switch self {
        case .pullOK: return "Yes, steady pull only"
        case .frameHooks: return "Use the frame hooks, not the eye"
        case .towOnly: return "No: towing or flatbed only"
        case .noPoint: return "No attachment point: call a tow truck"
        case .notStated: return "The manual doesn't say"
        }
    }

    /// What to do about it, in one line.
    public var advice: String {
        switch self {
        case .pullOK: return "Strap only. Straight ahead, slow and steady, no jerking."
        case .frameHooks: return "Hook to the rated frame hooks, straight ahead. Never the screw-in eye or the bumper."
        case .towOnly: return "The maker says not to pull it out with the eye. The safe call is a tow truck."
        case .noPoint: return "No eye and no hooks. Don't improvise a point."
        case .notStated: return "Treat it as a slow, straight pull with the strap only, or call a tow truck."
        }
    }

    public var tone: Tone {
        switch self {
        case .pullOK, .frameHooks: return .go
        case .towOnly, .noPoint: return .stop
        case .notStated: return .caution
        }
    }

    /// The kinetic rope line when the row doesn't give its own (follows the recovery hookup guide).
    public var defaultKineticRope: String {
        switch self {
        case .frameHooks:
            return "Kinetic rope: OK on the rated frame hooks or a rated receiver mount, under 5 mph. Never on a screw-in eye."
        case .pullOK:
            return "Kinetic rope: no. The manual allows a steady pull, not a snatch. Use the strap."
        case .towOnly, .notStated:
            return "Kinetic rope: no. A screw-in eye isn't a rated recovery point. Strap only, or a tow truck."
        case .noPoint:
            return "Kinetic rope: no. There's nothing rated to put it on."
        }
    }
}

/// One row of the tow eye lookup (docs/guides/recovery/tow-eye-lookup.csv, written by spec 18, verdicts by spec 21).
public struct TowEyeEntry: Hashable, Identifiable, Sendable {
    public var id: String { "\(make)|\(model)|\(years)" }
    public var make: String
    public var model: String
    public var years: String
    /// Where the eye screws in / the hooks are.
    public var frontTowEye: String
    /// Where the eye is stored.
    public var stored: String
    /// The bumper cover over the threaded hole.
    public var frontCover: String
    /// "left-hand", "right-hand"…
    public var thread: String
    public var notes: String
    /// manual / secondary / not checked.
    public var confidence: String
    public var source: String
    /// Can the eye or hooks pull it out when stuck (spec 21).
    public var verdict: TowEyeVerdict = .notStated
    /// What the owner's manual says about it, in plain words.
    public var manualSays: String = ""
    /// Where in the manual: "p. 412" (the page of the linked PDF) or a section name.
    public var manualPage: String = ""
    /// The row's own kinetic rope line; empty means the verdict's default.
    public var kineticRopeNote: String = ""

    public var kineticRope: String { kineticRopeNote.isEmpty ? verdict.defaultKineticRope : kineticRopeNote }

    /// The manual's PDF page as a number, when `manualPage` starts with "p. 123".
    public var pdfPage: Int? {
        let t = manualPage.lowercased()
        guard let r = t.range(of: #"^p(age)?\.?\s*(\d+)"#, options: .regularExpression) else { return nil }
        return Int(t[r].filter(\.isNumber))
    }

    /// The source link, opened at the cited page when it's a PDF.
    public var sourceURL: URL? {
        guard source.lowercased().hasPrefix("http"), var url = URL(string: source) else { return nil }
        if let p = pdfPage, url.path.lowercased().hasSuffix(".pdf"), url.fragment == nil,
           let u = URL(string: source + "#page=\(p)") { url = u }
        return url
    }

    /// The model years this row covers, from `years` ("2015-2020", "2018+", "2016 manual", "2020+ (2024 manual)").
    public var yearRange: ClosedRange<Int>? {
        let s = years
        if let r = s.range(of: #"(19|20)\d\d\s*[-–]\s*(19|20)\d\d"#, options: .regularExpression) {
            let ys = s[r].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
            if ys.count == 2, ys[0] <= ys[1] { return ys[0]...ys[1] }
        }
        if let r = s.range(of: #"(19|20)\d\d\s*\+"#, options: .regularExpression),
           let y = Int(s[r].filter(\.isNumber)) { return y...9999 }
        if let r = s.range(of: #"(19|20)\d\d"#, options: .regularExpression), let y = Int(s[r]) { return y...y }
        return nil
    }

    /// One line for the recovery log: "Yes, steady pull only (2018+)".
    public var verdictLine: String { verdict.title + (years.isEmpty ? "" : " (\(years))") }

    public init(make: String, model: String, years: String, frontTowEye: String, stored: String, frontCover: String,
                thread: String, notes: String, confidence: String, source: String, verdict: TowEyeVerdict = .notStated,
                manualSays: String = "", manualPage: String = "", kineticRopeNote: String = "") {
        self.make = make; self.model = model; self.years = years; self.frontTowEye = frontTowEye; self.stored = stored
        self.frontCover = frontCover; self.thread = thread; self.notes = notes; self.confidence = confidence
        self.source = source; self.verdict = verdict; self.manualSays = manualSays; self.manualPage = manualPage
        self.kineticRopeNote = kineticRopeNote
    }

    public var title: String { "\(make) \(model)" + (years.isEmpty ? "" : " (\(years))") }

    /// The row says there's no eye or hook to use: a tow truck job.
    public var noAttachPoint: Bool {
        let t = frontTowEye.lowercased()
        return t.hasPrefix("none") || t.contains("no tow eye") && !t.contains("hook")
    }

    public var leftHandThread: Bool { thread.lowercased().contains("left") }

    public var confidenceText: String {
        switch confidence.lowercased() {
        case "manual": return "From the owner's manual"
        case "secondary": return "From a dealer, forum or how-to source"
        default: return "Manual not checked"
        }
    }

    /// Cleans the "-" placeholders the CSV uses for "nothing here".
    static func clean(_ s: String?) -> String {
        let t = (s ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t == "-" || t == "–" ? "" : t
    }
}

public enum TowEyeLookup {
    public static func parse(_ csv: String) -> [TowEyeEntry] {
        CSVReader.records(csv).compactMap { r in
            let make = TowEyeEntry.clean(r["make"]), model = TowEyeEntry.clean(r["model"])
            guard !make.isEmpty else { return nil }
            return TowEyeEntry(make: make, model: model, years: TowEyeEntry.clean(r["years"]),
                               frontTowEye: TowEyeEntry.clean(r["front_tow_eye"]), stored: TowEyeEntry.clean(r["stored"]),
                               frontCover: TowEyeEntry.clean(r["front_cover"]), thread: TowEyeEntry.clean(r["thread"]),
                               notes: TowEyeEntry.clean(r["notes"]), confidence: TowEyeEntry.clean(r["confidence"]),
                               source: TowEyeEntry.clean(r["source"]),
                               verdict: TowEyeVerdict(csv: TowEyeEntry.clean(r["verdict"])),
                               manualSays: TowEyeEntry.clean(r["manual_says"]), manualPage: TowEyeEntry.clean(r["manual_page"]),
                               kineticRopeNote: TowEyeEntry.clean(r["kinetic_rope"]))
        }
    }

    /// The rows for a vehicle typed into the recovery log. Tries make + model, then the model alone (people type
    /// "Dodge" for a Ram), then narrows to the rows whose years include `year` when one is given and fits.
    /// Empty when there's no model yet: a make alone would match too much.
    public static func rows(make: String, model: String, year: String = "", in entries: [TowEyeEntry]) -> [TowEyeEntry] {
        let mk = make.trimmingCharacters(in: .whitespaces), md = model.trimmingCharacters(in: .whitespaces)
        guard !normalize(md).isEmpty else { return [] }
        var found = search("\(mk) \(md)", in: entries)
        if found.isEmpty { found = search(md, in: entries) }
        if let y = modelYear(year) {
            let fits = found.filter { $0.yearRange?.contains(y) ?? false }
            if !fits.isEmpty { found = fits }
        }
        return found
    }

    /// "2014", "14", "'14" -> 2014. Nil when it isn't a plausible model year.
    public static func modelYear(_ s: String) -> Int? {
        let digits = s.filter(\.isNumber)
        guard let n = Int(digits) else { return nil }
        switch digits.count {
        case 2: return 2000 + n
        case 4 where (1950...2100).contains(n): return n
        default: return nil
        }
    }

    /// Entries matching every word of the query in make + model (e.g. "honda civic", "f150", "chevy equinox").
    /// Empty query = everything, sorted by make and model.
    public static func search(_ query: String, in entries: [TowEyeEntry]) -> [TowEyeEntry] {
        let words = normalize(query).split(separator: " ").map(String.init).map(alias)
        let sorted = entries.sorted { ($0.make, $0.model) < ($1.make, $1.model) }
        guard !words.isEmpty else { return sorted }
        return sorted.filter { e in
            let hay = normalize("\(e.make) \(e.model)")
            let compact = hay.replacingOccurrences(of: " ", with: "")
            return words.allSatisfy { hay.contains($0) || compact.contains($0) }
        }
    }

    static func normalize(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ")
    }

    static func alias(_ w: String) -> String {
        switch w {
        case "chevy": return "chevrolet"
        case "vw": return "volkswagen"
        case "merc", "benz": return "mercedes"
        default: return w
        }
    }

    /// The makes in the list, for quick buttons.
    public static func makes(_ entries: [TowEyeEntry]) -> [String] {
        Array(Set(entries.map(\.make))).sorted()
    }
}
