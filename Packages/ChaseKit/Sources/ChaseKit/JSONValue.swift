import Foundation

/// Any JSON value. Used to keep each module's settings and extra export data as free-form JSON, so modules can add
/// their own Codable types without touching a shared struct.
public enum JSONValue: Codable, Hashable, Sendable {
    case null
    case bool(Bool)
    /// Whole numbers stay integers (so Int fields decode on every platform).
    case int(Int)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let i = try? c.decode(Int.self) { self = .int(i) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else if let o = try? c.decode([String: JSONValue].self) { self = .object(o) }
        else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not a JSON value") }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .int(let i): try c.encode(i)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let o) = self { return o }
        return nil
    }

    /// Encodes any Codable value as a JSONValue.
    public static func from<T: Encodable>(_ value: T) throws -> JSONValue {
        let data = try JSONEncoder.chaseKit.encode(value)
        return try JSONDecoder.chaseKit.decode(JSONValue.self, from: data)
    }

    /// Decodes this value as `T`.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        let data = try JSONEncoder.chaseKit.encode(self)
        return try JSONDecoder.chaseKit.decode(T.self, from: data)
    }

    /// Recursively overlays `over` onto `self`: objects merge key by key; anything else (arrays included) replaces.
    /// A `null` in `over` keeps the base value (so a hand-edited file can't null out a required field).
    public func merged(with over: JSONValue) -> JSONValue {
        switch (self, over) {
        case (.object(let base), .object(let top)):
            var out = base
            for (k, v) in top {
                if case .null = v { continue }
                out[k] = out[k].map { $0.merged(with: v) } ?? v
            }
            return .object(out)
        case (_, .null):
            return self
        default:
            return over
        }
    }
}

public extension JSONEncoder {
    /// The one encoder style for every ChaseKit file: ISO 8601 dates, sorted keys (stable diffs), pretty printed.
    static var chaseKit: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    /// Same as `chaseKit` but on one line (JSON Lines files, network posts).
    static var chaseKitCompact: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }
}

public extension JSONDecoder {
    /// Reads ISO 8601 dates with or without fractional seconds.
    static var chaseKit: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            if let n = try? c.decode(Double.self) { return Date(timeIntervalSince1970: n) }
            let s = try c.decode(String.self)
            if let date = ISO8601.parse(s) { return date }
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "Not an ISO 8601 date: \(s)")
        }
        return d
    }
}

/// ISO 8601 helpers (thread-safe: formatters are created per call).
public enum ISO8601 {
    public static func parse(_ s: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: s) { return d }
        let frac = ISO8601DateFormatter()
        frac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return frac.date(from: s)
    }

    public static func string(_ d: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: d)
    }
}
