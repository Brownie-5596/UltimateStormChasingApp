import Foundation

/// A word or phrase the voice should say differently ("Mcalester" -> "Mac Alester").
public struct Pronunciation: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var find: String
    public var say: String
    public var matchCase: Bool

    public init(id: String = UUID().uuidString, find: String, say: String, matchCase: Bool = false) {
        self.id = id
        self.find = find
        self.say = say
        self.matchCase = matchCase
    }
}

/// Text rewritten for speech, with a way to map positions back to the original (for word highlighting and resuming).
public struct SpeechRewrite: Sendable {
    public let text: String
    /// Replaced spans, in order: (start in new text, length in new, start in original, length in original), UTF-16.
    let spans: [(newStart: Int, newLength: Int, oldStart: Int, oldLength: Int)]

    /// Maps a spoken range back to the original text; a range inside a replacement maps to the whole replaced word.
    public func originalRange(_ r: NSRange) -> NSRange {
        let start = originalOffset(r.location)
        var end = originalOffset(r.location + r.length)
        for s in spans where r.location >= s.newStart && r.location < s.newStart + s.newLength {
            end = max(end, s.oldStart + s.oldLength)
        }
        return NSRange(location: start, length: max(1, end - start))
    }

    /// Maps a UTF-16 offset in `text` back to the original string.
    public func originalOffset(_ newOffset: Int) -> Int {
        var delta = 0
        for s in spans {
            if newOffset < s.newStart { break }
            if newOffset < s.newStart + s.newLength { return s.oldStart }
            delta = (s.oldStart + s.oldLength) - (s.newStart + s.newLength)
        }
        return newOffset + delta
    }
}

public enum SpeechRewriter {
    public struct Rule {
        let regex: NSRegularExpression
        let template: String

        public init?(pattern: String, template: String, caseInsensitive: Bool = true) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else { return nil }
            regex = re
            self.template = template
        }

        /// A literal word or phrase (whole words only).
        public init?(word: String, say: String, matchCase: Bool = false) {
            let trimmed = word.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            let escaped = NSRegularExpression.escapedPattern(for: trimmed)
            let start = trimmed.first!.isLetter || trimmed.first!.isNumber ? "\\b" : ""
            let end = trimmed.last!.isLetter || trimmed.last!.isNumber ? "\\b" : ""
            self.init(pattern: start + escaped + end, template: NSRegularExpression.escapedTemplate(for: say), caseInsensitive: !matchCase)
        }
    }

    public static func rules(for pronunciations: [Pronunciation]) -> [Rule] {
        pronunciations.compactMap { Rule(word: $0.find, say: $0.say, matchCase: $0.matchCase) }
    }

    /// Weather abbreviations expanded when reading products (AFDs, MDs...).
    public static let jargon: [Rule] = {
        let pairs: [(String, String)] = [
            ("\\bMLCAPE\\b", "mixed layer cape"), ("\\bMUCAPE\\b", "most unstable cape"), ("\\bSBCAPE\\b", "surface based cape"),
            ("\\bMLCIN\\b", "mixed layer inhibition"), ("\\bCAPE\\b", "cape"), ("\\bSRH\\b", "storm relative helicity"),
            ("\\bJ/kg\\b", "joules per kilogram"), ("\\bm2/s2\\b", "meters squared per second squared"), ("\\bkts?\\b", "knots"),
            ("\\bmph\\b", "miles per hour"), ("\\bLLJ\\b", "low level jet"), ("\\bQLCS\\b", "Q L C S"), ("\\bMCS\\b", "M C S"),
            ("\\bMCV\\b", "M C V"), ("\\bLCL\\b", "L C L"), ("\\bWAA\\b", "warm air advection"), ("\\bCAA\\b", "cold air advection"),
            ("\\bPWATs?\\b", "precipitable water"), ("\\bQPF\\b", "rainfall forecast"), ("\\bPoPs?\\b", "rain chances"),
            ("\\bTSTMS?\\b", "thunderstorms"), ("\\bSHRA\\b", "rain showers"), ("\\bVFR\\b", "V F R"), ("\\bMVFR\\b", "M V F R"),
            ("\\bIFR\\b", "I F R"), ("\\bCWA\\b", "forecast area"), ("\\bNWS\\b", "N W S"), ("\\bSPC\\b", "S P C"), ("\\bWPC\\b", "W P C"),
            ("\\bNBM\\b", "N B M"), ("\\bGFS\\b", "G F S"), ("\\bECMWF\\b", "European model"), ("\\bHRRR\\b", "H R R R"),
            ("\\bCAMs\\b", "high resolution models"), ("\\bdeg F\\b", "degrees"), ("\\bUTC\\b", "U T C"), ("\\b(\\d{1,2})Z\\b", "$1 Z"),
            ("\\bsfc\\b", "surface"), ("\\baob\\b", "above"), ("\\bmb\\b", "millibars"), ("\\bhPa\\b", "hectopascals"), ("&&", " "),
        ]
        return pairs.compactMap { Rule(pattern: $0.0, template: $0.1, caseInsensitive: false) }
    }()

    /// Applies rules in one pass (earliest match wins; earlier rules win ties) and remembers how positions moved.
    public static func apply(_ text: String, rules: [Rule]) -> SpeechRewrite {
        let ns = text as NSString
        guard !rules.isEmpty, ns.length > 0 else { return SpeechRewrite(text: text, spans: []) }
        var hits: [(range: NSRange, replacement: String, order: Int)] = []
        for (i, r) in rules.enumerated() {
            for m in r.regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where m.range.length > 0 {
                hits.append((m.range, r.regex.replacementString(for: m, in: text, offset: 0, template: r.template), i))
            }
        }
        hits.sort { $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.order < $1.order }
        var out = ""
        var spans: [(Int, Int, Int, Int)] = []
        var cursor = 0
        var newLen = 0
        for h in hits where h.range.location >= cursor {
            let before = ns.substring(with: NSRange(location: cursor, length: h.range.location - cursor))
            out += before
            newLen += (before as NSString).length
            let repl = h.replacement
            let replLen = (repl as NSString).length
            spans.append((newLen, replLen, h.range.location, h.range.length))
            out += repl
            newLen += replLen
            cursor = h.range.location + h.range.length
        }
        out += ns.substring(from: cursor)
        return SpeechRewrite(text: out, spans: spans.map { (newStart: $0.0, newLength: $0.1, oldStart: $0.2, oldLength: $0.3) })
    }

    /// Splits text into sentences for speaking with pauses in between: (UTF-16 offset, sentence).
    /// Doesn't split after "St." / "Mt." / decimals / initials like "N.W.S.".
    public static func sentences(_ text: String) -> [(offset: Int, text: String)] {
        let ns = text as NSString
        let abbreviations: Set<String> = ["St", "Mt", "Ft", "Pt", "Co", "Jct", "Hwy", "No", "Dr", "Ave", "Blvd", "Rd", "Mr", "Mrs", "Dr", "vs"]
        var out: [(Int, String)] = []
        var start = 0
        var i = 0
        let length = ns.length
        while i < length {
            let c = ns.character(at: i)
            if c == 46 || c == 33 || c == 63 { // . ! ?
                var j = i + 1
                while j < length, ns.character(at: j) == 34 || ns.character(at: j) == 41 { j += 1 } // closing quote/paren
                if j >= length { break }
                let next = ns.character(at: j)
                if next == 32 || next == 10 { // followed by a space or newline
                    var k = j
                    while k < length, ns.character(at: k) == 32 || ns.character(at: k) == 10 { k += 1 }
                    let word = ns.substring(with: NSRange(location: start, length: i - start)).split(separator: " ").last.map(String.init) ?? ""
                    let isAbbrev = c == 46 && (abbreviations.contains(word) || (word.count == 1 && word.first!.isUppercase))
                    if k < length, !isAbbrev {
                        let sentence = ns.substring(with: NSRange(location: start, length: j - start))
                        if !sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((start, sentence)) }
                        start = k
                        i = k
                        continue
                    }
                }
            }
            i += 1
        }
        if start < length {
            let rest = ns.substring(from: start)
            if !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((start, rest)) }
        }
        return out.map { (offset: $0.0, text: $0.1) }
    }
}
