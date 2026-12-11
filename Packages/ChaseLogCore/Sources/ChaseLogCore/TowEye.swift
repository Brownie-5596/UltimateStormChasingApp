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

/// One row of the tow eye lookup (docs/guides/recovery/tow-eye-lookup.csv, written by spec 18).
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
    /// manual / secondary / unverified.
    public var confidence: String
    public var source: String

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
        default: return "Not verified"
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
                               source: TowEyeEntry.clean(r["source"]))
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
