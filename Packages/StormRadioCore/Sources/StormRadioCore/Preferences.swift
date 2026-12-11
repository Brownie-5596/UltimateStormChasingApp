import Foundation

/// When to hold back on downloads that aren't about alerts.
public enum DataSaverMode: String, CaseIterable, Codable, Sendable {
    case off
    /// On cellular (and whenever iOS Low Data Mode is on).
    case cellular
    case always

    public var label: String {
        switch self {
        case .off: return "Off"
        case .cellular: return "On cellular"
        case .always: return "Always"
        }
    }
}

/// Data use. Alerts always come first; everything else waits until you look at it.
public struct DataSettings: Codable, Hashable, Sendable {
    public var saver: DataSaverMode
    /// Keep the NWS office feed up to date in the background (needed to announce new damage surveys).
    /// Off: it only loads while you're looking at Feed › NWS offices.
    public var officeFeedInBackground: Bool
    /// On the Chasers tab, fetch new frames from live streams on every refresh (off: when you open the tab or tap New frames).
    public var autoFrames: Bool

    public init(saver: DataSaverMode = .cellular, officeFeedInBackground: Bool = false, autoFrames: Bool = true) {
        self.saver = saver
        self.officeFeedInBackground = officeFeedInBackground
        self.autoFrames = autoFrames
    }

    /// Whether to save data right now.
    public func saving(cellular: Bool, lowDataMode: Bool) -> Bool {
        if lowDataMode { return true }
        switch saver {
        case .off: return false
        case .cellular: return cellular
        case .always: return true
        }
    }
}

/// How often each source is checked. NWS alerts are never slowed down.
public enum DataPlan {
    public enum Source: Sendable { case alerts, reports, spc, forecasts, officeFeed, chasers }

    public static func interval(_ base: Int, _ source: Source, saving: Bool) -> Int {
        guard saving else { return base }
        switch source {
        case .alerts: return base
        case .reports: return max(base * 2, 120)
        case .spc: return max(Int(Double(base) * 2.5), 300)
        case .forecasts: return max(base * 3, 900)
        case .officeFeed: return max(base * 2, 600)
        case .chasers: return max(Int(Double(base) * 2.5), 600)
        }
    }
}

/// The big buttons on the Radio tab (you pick which and in what order; the rest are under More).
public enum QuickAction: String, CaseIterable, Codable, Sendable {
    case repeatLast, stopTalking, nearbyAlerts, snooze, refresh
    case stormReports, latestMD, nearestMD, watches, day1, day2, afd, hwo
    case scanners, mixer, radio, links, products, chasers, settings

    public static let defaultOrder: [QuickAction] = [.repeatLast, .stopTalking, .nearbyAlerts, .scanners, .stormReports, .nearestMD, .day1, .snooze]

    public var label: String {
        switch self {
        case .repeatLast: return "Repeat last"
        case .stopTalking: return "Stop talking"
        case .nearbyAlerts: return "Nearby alerts"
        case .snooze: return "Snooze"
        case .refresh: return "Refresh now"
        case .stormReports: return "Storm reports"
        case .latestMD: return "Latest MD"
        case .nearestMD: return "Nearest MD"
        case .watches: return "SPC watches"
        case .day1: return "Day 1 outlook"
        case .day2: return "Day 2 outlook"
        case .afd: return "Forecast discussion"
        case .hwo: return "Weather outlook"
        case .scanners: return "Scanners"
        case .mixer: return "Scanner mixer"
        case .radio: return "Your radio"
        case .links: return "Links"
        case .products: return "Products"
        case .chasers: return "Chasers"
        case .settings: return "Settings"
        }
    }

    public var icon: String {
        switch self {
        case .repeatLast: return "arrow.counterclockwise"
        case .stopTalking: return "speaker.slash"
        case .nearbyAlerts: return "exclamationmark.triangle"
        case .snooze: return "moon.zzz"
        case .refresh: return "arrow.clockwise"
        case .stormReports: return "person.wave.2"
        case .latestMD: return "doc.text.magnifyingglass"
        case .nearestMD: return "scope"
        case .watches: return "eye.trianglebadge.exclamationmark"
        case .day1, .day2: return "map"
        case .afd: return "text.book.closed"
        case .hwo: return "exclamationmark.bubble"
        case .scanners: return "antenna.radiowaves.left.and.right"
        case .mixer: return "slider.vertical.3"
        case .radio: return "radio"
        case .links: return "link"
        case .products: return "doc.text.magnifyingglass"
        case .chasers: return "video"
        case .settings: return "gearshape"
        }
    }

    /// The More list's sections, in order.
    public static let groups = ["Radio", "Read aloud", "Listen & watch", "More"]

    /// Where it's listed under More.
    public var group: String {
        switch self {
        case .repeatLast, .stopTalking, .nearbyAlerts, .snooze, .refresh: return "Radio"
        case .stormReports, .latestMD, .nearestMD, .watches, .day1, .day2, .afd, .hwo: return "Read aloud"
        case .scanners, .mixer, .radio, .chasers: return "Listen & watch"
        case .links, .products, .settings: return "More"
        }
    }
}

/// How the app shows things.
public struct DisplaySettings: Codable, Hashable, Sendable {
    /// Flash a banner (in the warning's color) when a new alert comes in.
    public var flashBanner: Bool
    /// Only for announcements at least this important (1–10).
    public var flashMinimumPriority: Int
    /// Scrolling ticker of the alerts in range at the top of the Radio tab.
    public var ticker: Bool
    /// Radio tab buttons (`QuickAction` raw values) in order.
    public var quickButtons: [String]

    public init(flashBanner: Bool = true, flashMinimumPriority: Int = 6, ticker: Bool = true,
                quickButtons: [String] = QuickAction.defaultOrder.map(\.rawValue)) {
        self.flashBanner = flashBanner
        self.flashMinimumPriority = flashMinimumPriority
        self.ticker = ticker
        self.quickButtons = quickButtons
    }

    public var quickActions: [QuickAction] { quickButtons.compactMap(QuickAction.init(rawValue:)) }

    /// Whether an announcement flashes the banner: new warnings and watches, MDs, entering a warning and storms heading
    /// your way, at or above the minimum priority. Updates, cancellations, reports and products don't.
    public func flashes(_ a: Announcement) -> Bool {
        guard flashBanner else { return false }
        let kinds: Set<AnnouncementCategory> = [.warning, .location, .path, .watch, .md]
        return kinds.contains(a.category) && a.priority >= flashMinimumPriority
    }
}
