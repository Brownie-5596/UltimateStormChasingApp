import Foundation

/// The Live Activity's content (ActivityKit `ContentState` in the app and widget extension). Local updates only: the
/// running app updates it; there is no push with a free Apple ID. Kept small (ActivityKit's limit is about 4 KB).
public struct RadioLiveState: Codable, Hashable, Sendable {
    /// "Tornado Warning" / "Storm headed your way" / "Monitoring"
    public var headline: String
    /// "6 mi NW · ahead-left · ends 7:45 PM"
    public var detail: String
    /// What the countdown counts to (alert end, storm arrival), if anything.
    public var countdownTo: Date?
    /// "Ends in" / "Arrives in"
    public var countdownLabel: String
    public var colorHex: String
    /// Last thing the radio said.
    public var lastMessage: String
    public var updated: Date
    public var quiet: Bool

    public init(headline: String, detail: String, countdownTo: Date? = nil, countdownLabel: String = "", colorHex: String = "#5B3FD6",
                lastMessage: String = "", updated: Date, quiet: Bool = false) {
        self.headline = headline
        self.detail = detail
        self.countdownTo = countdownTo
        self.countdownLabel = countdownLabel
        self.colorHex = colorHex
        self.lastMessage = lastMessage
        self.updated = updated
        self.quiet = quiet
    }

    /// Built from the widget snapshot (plus a storm-track arrival, which wins when it's sooner than the alert's end).
    public static func make(from s: RadioSnapshot, stormArrival: SnapshotPing? = nil, now: Date) -> RadioLiveState {
        let last = s.lastMessage.map { $0.title } ?? ""
        let quiet = (s.quietUntil ?? .distantPast) > now
        if let arrival = stormArrival, arrival.date > now, s.nearestAlert?.inside != true {
            return RadioLiveState(headline: arrival.title, detail: s.nearestAlert.map { "\($0.title) · \($0.detail)" } ?? "Radar estimate",
                                  countdownTo: arrival.date, countdownLabel: "Arrives in", colorHex: "#FF3B30", lastMessage: last,
                                  updated: now, quiet: quiet)
        }
        if let a = s.nearestAlert {
            let more = s.alertCount > 1 ? " · \(s.alertCount - 1) more" : ""
            return RadioLiveState(headline: a.title, detail: a.detail + more, countdownTo: a.ends.flatMap { $0 > now ? $0 : nil },
                                  countdownLabel: "Ends in", colorHex: a.colorHex, lastMessage: last, updated: now, quiet: quiet)
        }
        return RadioLiveState(headline: s.monitoring ? "Monitoring · no alerts nearby" : "Radio off",
                              detail: s.profileName, countdownTo: s.nextPing?.date, countdownLabel: s.nextPing.map { $0.title } ?? "",
                              colorHex: "#5B3FD6", lastMessage: last, updated: now, quiet: quiet)
    }
}
