import Foundation

/// One of the graphics an NWS office puts out ("Weather Story"): snowfall maps, timing, travel impacts.
public struct WeatherStory: Codable, Hashable, Identifiable, Sendable {
    public var office: String
    public var title: String
    public var summary: String
    /// The words in the picture, for reading aloud.
    public var pictureText: String
    public var updated: Date
    public var ends: Date?
    public var order: Int
    public var picture: URL
    /// Changes when the office updates it.
    public var id: String { "\(picture.lastPathComponent)@\(Int(updated.timeIntervalSince1970))" }

    public var officeName: String { NWSOffices.office(office)?.city ?? office }
    public var spoken: String { ["\(title).", summary.isEmpty ? pictureText : summary].filter { $0.count > 1 }.joined(separator: " ") }
}

public enum WeatherStories {
    public static func url(_ office: String) -> URL { URL(string: "https://api.weather.gov/offices/\(NWSOffices.shortID(office).uppercased())/weatherstories")! }

    public struct NotTheFeed: LocalizedError { public var errorDescription: String? { "The weather service sent something unexpected." } }

    /// Current graphics in the office's own order.
    public static func parse(_ data: Data, office: String, now: Date) throws -> [WeatherStory] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["stories"] as? [Any] else { throw NotTheFeed() }
        func text(_ v: Any?) -> String { ((v as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        return list.compactMap { x -> WeatherStory? in
            guard let s = x as? [String: Any], let link = URL(string: text(s["download"])), link.scheme == "https",
                  let updated = WxDate.iso(text(s["updateTime"])) ?? WxDate.iso(text(s["startTime"])) else { return nil }
            let ends = WxDate.iso(text(s["endTime"]))
            if let ends, ends < now { return nil }
            let title = text(s["title"])
            return WeatherStory(office: NWSOffices.shortID(office).uppercased(), title: title.isEmpty ? "Weather story" : title, summary: text(s["description"]),
                                pictureText: text(s["altText"]), updated: updated, ends: ends, order: (s["order"] as? NSNumber)?.intValue ?? 99, picture: link)
        }.sorted { ($0.order, $1.updated) < ($1.order, $0.updated) }
    }

    /// Which to tell you about: new or updated in the last 2 hours. Nothing for an office that's read for the first time.
    public static func fresh(_ now: [WeatherStory], seen: Set<String>, knownOffices: Set<String>, at date: Date) -> [WeatherStory] {
        now.filter { knownOffices.contains($0.office) && !seen.contains($0.id) && date.timeIntervalSince($0.updated) < 2 * 3600 }
    }
}
