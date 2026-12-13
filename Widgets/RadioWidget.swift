import WidgetKit
import SwiftUI
import CoreLocation
import StormRadioCore
import RadioPlusShared

/// Home screen and lock screen widget: the alert nearest you, sunset, and the next reminder.
///
/// Reads the snapshot the app writes when the sideloader set up app sharing (an App Group). Otherwise it downloads
/// the alerts for your location itself (one small request to api.weather.gov every 15 minutes or so) and works out
/// sunset on the device.
struct RadioWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "RadioWidget", provider: RadioWidgetProvider()) { entry in
            RadioWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(red: 0.08, green: 0.07, blue: 0.16) }
        }
        .configurationDisplayName("Storm radio")
        .description("The warning nearest you, sunset and the next reminder.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}

struct RadioWidgetEntry: TimelineEntry {
    var date: Date
    var snapshot: RadioSnapshot?
    /// "From the app" / "Your location"
    var source: String
    var problem: String?
}

struct RadioWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> RadioWidgetEntry {
        RadioWidgetEntry(date: Date(), snapshot: Self.sample, source: "Sample")
    }

    func getSnapshot(in context: Context, completion: @escaping (RadioWidgetEntry) -> Void) {
        if context.isPreview { completion(placeholder(in: context)); return }
        Task { completion(await Self.load()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<RadioWidgetEntry>) -> Void) {
        Task {
            let e = await Self.load()
            let next = Date().addingTimeInterval(e.source == "From the app" ? 10 * 60 : 15 * 60)
            completion(Timeline(entries: [e], policy: .after(next)))
        }
    }

    static let sample = RadioSnapshot(updated: Date(), monitoring: true, profileName: "Chase day",
                                      nearestAlert: SnapshotAlert(title: "Severe Thunderstorm Warning", detail: "12 mi W · ahead-left",
                                                                  ends: Date().addingTimeInterval(1800), colorHex: "#FFA500"),
                                      alertCount: 2, sunset: Date().addingTimeInterval(3 * 3600),
                                      nextPing: SnapshotPing(title: "Sunset reminder", date: Date().addingTimeInterval(2 * 3600)))

    static func load() async -> RadioWidgetEntry {
        let now = Date()
        if let s = RadioSharedContainer.readSnapshot(), !s.isStale(now: now, maxMinutes: 30) {
            return RadioWidgetEntry(date: now, snapshot: s, source: "From the app")
        }
        guard let loc = await WidgetLocation.current() else {
            return RadioWidgetEntry(date: now, snapshot: RadioSharedContainer.readSnapshot(), source: "Your location",
                                    problem: "Allow location for widgets: Settings › Ultimate Chase › Location")
        }
        let p = GeoPoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude)
        let sunset = SunTimes.nextSunset(after: now, at: p, timeZone: .current)
        let sunrise = SunTimes.day(now, at: p, timeZone: .current).sunrise.flatMap { $0 > now ? $0 : nil }
            ?? SunTimes.day(now.addingTimeInterval(86_400), at: p, timeZone: .current).sunrise
        var snap = RadioSnapshot(updated: now, monitoring: false, profileName: "Your location", sunset: sunset, sunrise: sunrise)
        do {
            let alerts = try await fetchAlerts(p)
            let ranked = alerts.sorted { rank($0.event) > rank($1.event) }
            if let top = ranked.first {
                snap.nearestAlert = SnapshotAlert(title: top.event, detail: "Your location", ends: top.endTime,
                                                  colorHex: color(top.event), inside: true)
            }
            snap.alertCount = alerts.count
            return RadioWidgetEntry(date: now, snapshot: snap, source: "Your location")
        } catch {
            return RadioWidgetEntry(date: now, snapshot: snap, source: "Your location", problem: "Couldn't reach the Weather Service")
        }
    }

    static func fetchAlerts(_ p: GeoPoint) async throws -> [WeatherAlert] {
        var c = URLComponents(string: "https://api.weather.gov/alerts/active")!
        c.queryItems = [URLQueryItem(name: "point", value: String(format: "%.4f,%.4f", p.lat, p.lon))]
        var req = URLRequest(url: c.url!, timeoutInterval: 20)
        req.setValue("UltimateChase/1.0 (personal storm chasing app)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw URLError(.badServerResponse) }
        return try NWSAlertParser.parseCollection(data).filter { $0.endTime.map { $0 > Date() } ?? true }
    }

    static func rank(_ event: String) -> Int {
        switch event {
        case "Tornado Warning": return 100
        case "Extreme Wind Warning": return 95
        case "Severe Thunderstorm Warning": return 90
        case "Flash Flood Warning": return 85
        case "Blizzard Warning", "Snow Squall Warning", "Ice Storm Warning": return 80
        default:
            if event.hasSuffix("Warning") { return 70 }
            if event.hasSuffix("Watch") { return 50 }
            if event.hasSuffix("Advisory") { return 30 }
            return 10
        }
    }

    static func color(_ event: String) -> String {
        switch event {
        case "Tornado Warning": return "#FF0000"
        case "Extreme Wind Warning": return "#FF8C00"
        case "Severe Thunderstorm Warning": return "#FFA500"
        case "Flash Flood Warning": return "#8B0000"
        case "Tornado Watch": return "#FFFF00"
        case "Severe Thunderstorm Watch": return "#DB7093"
        case "Blizzard Warning": return "#FF4500"
        case "Winter Storm Warning": return "#FF69B4"
        case "Winter Weather Advisory": return "#7B68EE"
        default:
            if event.hasSuffix("Warning") { return "#FF6347" }
            if event.hasSuffix("Watch") { return "#FFD700" }
            return "#5B9BD5"
        }
    }
}

/// One location fix for the widget (it can't keep GPS running).
@MainActor
enum WidgetLocation {
    static func current() async -> CLLocation? {
        let m = CLLocationManager()
        guard m.isAuthorizedForWidgetUpdates else { return nil }
        if let l = m.location, Date().timeIntervalSince(l.timestamp) < 30 * 60 { return l }
        return await OneShot().locate(m) ?? m.location
    }

    private final class OneShot: NSObject, CLLocationManagerDelegate {
        private var cont: CheckedContinuation<CLLocation?, Never>?

        func locate(_ m: CLLocationManager) async -> CLLocation? {
            await withCheckedContinuation { c in
                cont = c
                m.delegate = self
                m.desiredAccuracy = kCLLocationAccuracyKilometer
                m.requestLocation()
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.finish(nil) }
            }
        }

        private func finish(_ l: CLLocation?) {
            cont?.resume(returning: l)
            cont = nil
        }

        func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) { finish(locations.last) }
        func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { finish(nil) }
    }
}

// MARK: - Views

struct RadioWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: RadioWidgetEntry

    var body: some View {
        switch family {
        case .accessoryInline: inline
        case .accessoryRectangular: rectangular
        case .systemMedium: medium
        default: small
        }
    }

    private var alert: SnapshotAlert? { entry.snapshot?.nearestAlert }

    private var inline: some View {
        if let a = alert { return Text("\(a.title) · \(a.detail)") }
        if let s = entry.snapshot?.sunset { return Text("No alerts · sunset \(s, style: .time)") }
        return Text("No alerts")
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let a = alert {
                Text(a.title).font(.headline).lineLimit(1)
                Text(a.detail).font(.caption).lineLimit(1)
                if let end = a.ends, end > entry.date { Text("Ends \(end, style: .time)").font(.caption2) }
            } else {
                Text("No alerts nearby").font(.headline)
                if let s = entry.snapshot?.sunset { Text("Sunset \(s, style: .time)").font(.caption) }
                if let p = entry.snapshot?.nextPing { Text("\(p.title) \(p.date, style: .time)").font(.caption2).lineLimit(1) }
            }
        }
    }

    private var alertBlock: some View {
        Group {
            if let a = alert {
                VStack(alignment: .leading, spacing: 4) {
                    Text(a.title).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                    Text(a.detail).font(.caption).lineLimit(1)
                    if let end = a.ends, end > entry.date { Text("Ends \(end, style: .time)").font(.caption2) }
                    if let n = entry.snapshot?.alertCount, n > 1 { Text("+\(n - 1) more").font(.caption2) }
                }
                .foregroundStyle(Color.radioPrefersDarkText(a.colorHex) ? Color.black : Color.white)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(radioHex: a.colorHex), in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Label("No alerts", systemImage: "checkmark.shield").font(.headline)
                    Text(entry.snapshot?.monitoring == true ? "Radio on · \(entry.snapshot?.profileName ?? "")" : entry.source)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .foregroundStyle(.white)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let s = entry.snapshot?.sunset {
                Label { Text(s, style: .time) } icon: { Image(systemName: "sunset.fill") }.font(.caption)
            }
            if let p = entry.snapshot?.nextPing {
                Text("\(p.title) \(p.date, style: .time)").font(.caption2).lineLimit(1)
            }
            if let q = entry.snapshot?.quietUntil, q > entry.date {
                Label { Text("Quiet until \(q, style: .time)") } icon: { Image(systemName: "moon.fill") }.font(.caption2)
            }
            if let problem = entry.problem { Text(problem).font(.caption2).foregroundStyle(.orange).lineLimit(2) }
        }
        .foregroundStyle(.white.opacity(0.85))
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            alertBlock
            Spacer(minLength: 0)
            footer
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 10) {
            alertBlock
            VStack(alignment: .leading, spacing: 6) {
                footer
                Spacer(minLength: 0)
                if let last = entry.snapshot?.lastMessage {
                    Text("Last: \(last.title)").font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                }
                Text("Updated \(entry.snapshot?.updated ?? entry.date, style: .time)").font(.caption2).foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
