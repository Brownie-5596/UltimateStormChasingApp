import Foundation

/// Small text helpers shared by the log, exports and achievements.
public enum Fmt {
    /// "10,000".
    public static func thousands(_ v: Double) -> String {
        let n = Int(v.rounded())
        let digits = String(abs(n))
        var out = ""
        for (i, ch) in digits.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return (n < 0 ? "-" : "") + String(out.reversed())
    }

    /// "1.75", "2", "0.5" (up to `digits` decimals, no trailing zeros).
    public static func number(_ v: Double, digits: Int = 2) -> String {
        var s = String(format: "%.\(digits)f", v)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }

    /// "$42.10".
    public static func money(_ v: Double) -> String { String(format: "$%.2f", v) }
}
