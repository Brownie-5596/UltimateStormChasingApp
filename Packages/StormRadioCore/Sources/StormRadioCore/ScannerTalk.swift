import Foundation

/// Who's on the air according to a scanner stream's "now playing" text: the talkgroup (or channel) and, when the feed
/// sends it, the radio / unit ID. Feeds run by ProScan, SDRTrunk, Unitrunker and others put this in the stream's metadata.
public struct TalkLabel: Hashable, Sendable {
    public var talkgroup: String
    public var radio: String?

    public init(talkgroup: String, radio: String? = nil) {
        self.talkgroup = talkgroup
        self.radio = radio
    }

    /// "OKC PD Dispatch · radio 1234567"
    public var text: String { radio.map { "\(talkgroup) · radio \($0)" } ?? talkgroup }
}

public enum ScannerMetadata {
    /// Titles that mean "nothing on the air" or say nothing about who's talking.
    static let placeholders: Set<String> = [
        "scanning", "scanning...", "scanning…", "idle", "monitoring", "listening", "live", "stream", "audio",
        "broadcastify", "radioreference", "proscan", "unitrunker", "radiofeed", "sdrtrunk", "op25", "trunk recorder",
        "n/a", "na", "none", "unknown", "no metadata", "-", "--", "—", "...", "…", "null", "untitled",
    ]

    /// Cleans a stream title into a label, or nil when it says nothing useful (empty, "Scanning...", the feed's own name).
    public static func clean(_ raw: String, feedName: String = "") -> TalkLabel? {
        var s = raw.replacingOccurrences(of: "\u{0}", with: " ")
        s = s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–|:;,"))
        guard !s.isEmpty, !placeholders.contains(s.lowercased()) else { return nil }
        let key = normalized(s)
        guard !key.isEmpty, key != normalized(feedName) else { return nil }

        // "TO: OKC PD DISP FROM: 1234567"
        if let to = s.range(of: "TO:", options: .caseInsensitive) {
            let from = s.range(of: "FROM:", options: .caseInsensitive, range: to.upperBound..<s.endIndex)
            let tgEnd = from?.lowerBound ?? s.endIndex
            let tg = trimmed(String(s[to.upperBound..<tgEnd]))
            let radio = from.map { trimmed(String(s[$0.upperBound...])) }
            if !tg.isEmpty { return TalkLabel(talkgroup: tg, radio: radio.flatMap { $0.isEmpty ? nil : radioID($0) ?? $0 }) }
        }
        // "1234567 - OKC PD Dispatch" (ProScan's "[Radio ID] - [Talkgroup]") or "OKC PD Dispatch - 1234567".
        for sep in [" - ", " – ", " | ", ": "] {
            let parts = s.components(separatedBy: sep)
            guard parts.count == 2 else { continue }
            let a = trimmed(parts[0]), b = trimmed(parts[1])
            // "Norman PD - Scanning..." / "Norman PD - OPD Dispatch" on the Norman PD feed: keep only the useful half.
            if b.isEmpty || isPlaceholder(b) || normalized(b) == normalized(feedName) { return clean(a, feedName: feedName) }
            if a.isEmpty || isPlaceholder(a) || normalized(a) == normalized(feedName) { return clean(b, feedName: feedName) }
            if let id = radioID(a), !b.isEmpty, radioID(b) == nil, !isPlaceholder(b) { return TalkLabel(talkgroup: b, radio: id) }
            if let id = radioID(b), !a.isEmpty, radioID(a) == nil, !isPlaceholder(a) { return TalkLabel(talkgroup: a, radio: id) }
        }
        return TalkLabel(talkgroup: s)
    }

    /// "1234567", "ID 1234567", "RID: 1234567" → "1234567".
    static func radioID(_ s: String) -> String? {
        var t = s.uppercased()
        for prefix in ["RADIO ID", "UNIT ID", "RID", "UID", "ID", "RADIO", "UNIT"] where t.hasPrefix(prefix) {
            t = String(t.dropFirst(prefix.count))
            break
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " :#"))
        guard (3...10).contains(t.count), t.allSatisfy(\.isNumber) else { return nil }
        return t
    }

    static func isPlaceholder(_ s: String) -> Bool { placeholders.contains(s.lowercased()) }

    static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: " -–|:;,")) }

    /// Letters and digits only, lowercased ("Norman Police / Fire" → "normanpolicefire").
    static func normalized(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}

/// One transmission (or talkgroup change) on a scanner feed.
public struct TalkEntry: Identifiable, Hashable, Sendable {
    public var id: String
    public var feedID: String
    public var feedName: String
    /// Talkgroup / unit from the feed's metadata, when it sends it.
    public var detail: String?
    public var start: Date
    /// nil while it's still on the air.
    public var end: Date?

    public init(id: String = UUID().uuidString, feedID: String, feedName: String, detail: String? = nil, start: Date, end: Date? = nil) {
        self.id = id
        self.feedID = feedID
        self.feedName = feedName
        self.detail = detail
        self.start = start
        self.end = end
    }

    public var duration: TimeInterval? { end.map { max(0, $0.timeIntervalSince(start)) } }
}

/// Builds the "recent traffic" log from two signals: a feed starting / stopping to talk (measured from its audio) and the
/// feed's metadata naming the talkgroup. Tags often trail the audio by a few seconds, so a tag that arrives during a
/// transmission (or right after a short one) is attached to it; a tag on a feed that isn't measured gets its own entry.
public struct TalkTracker: Sendable {
    /// Newest first.
    public private(set) var entries: [TalkEntry] = []
    public var maxEntries = 100
    /// A tag this soon after a transmission started still belongs to it.
    public var lateTagWindow: TimeInterval = 8
    /// …as long as it ended no longer ago than this.
    public var lateTagAfterEnd: TimeInterval = 4
    /// Blips shorter than this with no tag are noise (static, a squelch tail), not traffic.
    public var minimumDuration: TimeInterval = 0.3
    private var open: [String: String] = [:]
    private var labels: [String: String] = [:]

    public init() {}

    /// The latest label a feed sent (nil after "Scanning..." or before any).
    public func label(feedID: String) -> String? { labels[feedID] }

    /// Whether `feedID` is talking right now. `lastTalk` is when its audio was last loud (the end of the transmission).
    /// Returns true when the log changed.
    @discardableResult
    public mutating func talking(_ on: Bool, feedID: String, feedName: String, at now: Date, lastTalk: Date? = nil) -> Bool {
        if on {
            guard open[feedID] == nil else { return false }
            let e = TalkEntry(feedID: feedID, feedName: feedName, detail: labels[feedID], start: now)
            entries.insert(e, at: 0)
            open[feedID] = e.id
            if entries.count > maxEntries { entries.removeLast(entries.count - maxEntries) }
            return true
        }
        guard let id = open.removeValue(forKey: feedID), let i = entries.firstIndex(where: { $0.id == id }) else { return false }
        let end = max(entries[i].start, min(lastTalk ?? now, now))
        if end.timeIntervalSince(entries[i].start) < minimumDuration && entries[i].detail == nil {
            entries.remove(at: i)
        } else {
            entries[i].end = end
        }
        return true
    }

    /// The feed's metadata changed (nil: "Scanning..." or nothing useful). Returns true when the log changed.
    @discardableResult
    public mutating func label(_ text: String?, feedID: String, feedName: String, at now: Date) -> Bool {
        let old = labels[feedID]
        labels[feedID] = text
        guard let text, text != old else { return false }
        if let i = entries.firstIndex(where: { $0.feedID == feedID }) {
            let e = entries[i]
            let current = e.end == nil
            let justEnded = e.end.map { now.timeIntervalSince($0) <= lateTagAfterEnd } ?? false
            if current || (justEnded && now.timeIntervalSince(e.start) <= lateTagWindow) {
                entries[i].detail = text
                return true
            }
        }
        // Nothing measured on this feed just now: the tag itself says someone's on the air.
        entries.insert(TalkEntry(feedID: feedID, feedName: feedName, detail: text, start: now, end: now), at: 0)
        if entries.count > maxEntries { entries.removeLast(entries.count - maxEntries) }
        return true
    }

    /// The feed left the mixer: close whatever it had open.
    @discardableResult
    public mutating func ended(feedID: String, at now: Date) -> Bool {
        labels[feedID] = nil
        return talking(false, feedID: feedID, feedName: "", at: now)
    }

    /// The most recent entry that's finished or still going.
    public var last: TalkEntry? { entries.first }
}

extension TalkEntry {
    /// "12 s ago", "3 min ago", "just now", for how long ago it ended (or started, if still going).
    public func agoText(now: Date = Date()) -> String {
        let s = Int(now.timeIntervalSince(end ?? start))
        if end == nil || s < 5 { return "just now" }
        if s < 60 { return "\(s) s ago" }
        if s < 3600 { return "\(s / 60) min ago" }
        return "\(s / 3600) h ago"
    }

    /// "4 s", "1 min 5 s".
    public var durationText: String? {
        guard let d = duration else { return nil }
        let s = Int(d.rounded())
        if s < 1 { return "<1 s" }
        return s < 60 ? "\(s) s" : "\(s / 60) min \(s % 60) s"
    }
}
