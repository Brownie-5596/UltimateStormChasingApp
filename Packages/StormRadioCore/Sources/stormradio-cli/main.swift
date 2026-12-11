import Foundation
import StormRadioCore

// Developer tool for testing the Storm Radio engine on a computer (macOS or Linux).
//
//   stormradio-cli defaults                         print the default settings file
//   stormradio-cli simulate --lat 35.2 --lon -97.4  run the monitor against live data
//        [--radius 150] [--minutes 0] [--settings file.json]
//   stormradio-cli phrase <alerts.geojson> --lat .. --lon ..   compose text for every alert in a saved feed
//   stormradio-cli replay <snap1.json> <snap2.json> ... --lat .. --lon ..   feed snapshots in order (tests updates)

var args = Array(CommandLine.arguments.dropFirst())

func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}

func loadSettings(_ path: String?) -> AppSettings {
    guard let p = path else { return AppSettings.defaults }
    do { return try SettingsIO.decode(try Data(contentsOf: URL(fileURLWithPath: p))) } catch {
        FileHandle.standardError.write("Could not read settings: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

func printAnnouncements(_ list: [Announcement]) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    for a in list {
        print("[\(f.string(from: a.date))] (\(a.category.rawValue), p\(a.priority), \(a.mode.rawValue)\(a.tone == .none ? "" : "+\(a.tone.rawValue)")) \(a.title)")
        print("    \u{1F50A} \(a.spokenText)")
    }
}

let command = args.first ?? "help"
args = Array(args.dropFirst())

switch command {
case "defaults":
    let data = try SettingsIO.encode(AppSettings.defaults)
    print(String(decoding: data, as: UTF8.self))

case "simulate":
    let lat = Double(option("--lat") ?? "") ?? 35.22
    let lon = Double(option("--lon") ?? "") ?? -97.44
    let radius = option("--radius").flatMap(Double.init)
    let minutes = Int(option("--minutes") ?? "0") ?? 0
    var settings = loadSettings(option("--settings"))
    var p = settings.activeProfile
    p.location.mode = .fixed
    p.location.fixedPoint = GeoPoint(lat: lat, lon: lon)
    if let r = radius {
        p.location.radiusMiles = r
        for k in p.alertRules.keys { p.alertRules[k]?.maxDistanceMiles = r }
        p.reports.maxDistanceMiles = r
    }
    settings.activeProfile = p
    let monitor = StormMonitor(settings: settings)
    print("Monitoring \(lat), \(lon) with profile '\(p.name)', radius \(p.location.radiusMiles) mi")
    let end = Date().addingTimeInterval(Double(minutes) * 60)
    var first = true
    repeat {
        var out: [Announcement] = []
        out += await monitor.pollAlerts()
        out += await monitor.pollReports()
        if first {
            out += await monitor.pollSPC()
            out += await monitor.pollAFD()
        }
        printAnnouncements(out)
        if first {
            print("\n--- Active alerts tracked: \(await monitor.activeEventCount)")
            for info in await monitor.activeAlertInfos().prefix(15) {
                print("  \(info.inRange ? "*" : " ") \(info.title)  risk \(info.risk)\(info.path.map { " IN PATH eta \(Int($0.etaMinutes ?? 0))m" } ?? "")")
            }
            print("\n--- Sources")
            for (k, s) in await monitor.status.sorted(by: { $0.key < $1.key }) {
                print("  \(k): \(s.ok ? "ok" : "ERROR \(s.lastError ?? "")") (\(s.itemCount))")
            }
            print("\n--- On-demand buttons")
            let buttons = [await monitor.nearbySummary(), await monitor.mdAnnouncement(), await monitor.outlookAnnouncement(day: 1),
                           await monitor.afdAnnouncement(), await monitor.reportsSummary()]
            printAnnouncements(buttons)
            first = false
        }
        if Date() < end { try await Task.sleep(nanoseconds: UInt64(settings.general.alertPollSeconds) * 1_000_000_000) }
    } while Date() < end

case "phrase":
    guard let file = args.first else { print("usage: phrase <alerts.json> --lat --lon"); exit(1) }
    let lat = Double(option("--lat") ?? "")
    let lon = Double(option("--lon") ?? "")
    let settings = loadSettings(option("--settings"))
    let ref = lat.flatMap { la in lon.map { GeoPoint(lat: la, lon: $0) } }
    let alerts = try NWSAlertParser.parseCollection(try Data(contentsOf: URL(fileURLWithPath: file)))
    let ph = AlertPhraser(options: settings.activeProfile.phrasing, template: settings.activeProfile.template)
    for a in alerts {
        let now = a.sent ?? Date()
        let r = ref ?? a.geometry.flatMap(Geo.centroid).map { Geo.destination(from: $0, bearingDegrees: 225, miles: 6) }
        let ctx = AlertContext(reference: r, now: now.addingTimeInterval(120), verb: a.primaryVTEC?.action == .new ? .issued : .updated)
        print("\(a.event) [\(a.primaryVTEC?.action.rawValue ?? "-")] \(a.id.suffix(12))")
        print("    \u{1F50A} \(ph.compose(a, ctx))\n")
    }

case "replay":
    let lat = Double(option("--lat") ?? "") ?? 35.22
    let lon = Double(option("--lon") ?? "") ?? -97.44
    var settings = loadSettings(option("--settings"))
    var p = settings.activeProfile
    p.location.mode = .fixed
    p.location.fixedPoint = GeoPoint(lat: lat, lon: lon)
    settings.activeProfile = p
    let monitor = StormMonitor(settings: settings)
    for file in args {
        let alerts = try NWSAlertParser.parseCollection(try Data(contentsOf: URL(fileURLWithPath: file)))
        let now = alerts.compactMap { $0.sent }.max() ?? Date()
        print("== \(file) (\(alerts.count) alerts)")
        printAnnouncements(await monitor.process(alerts: alerts, now: now.addingTimeInterval(60)))
    }

case "iem":
    // Replay a past event from the Iowa Environmental Mesonet text archive, e.g.
    //   iem --pils TORTSA,SVSTSA --start 2024-05-07T01:30:00Z --end 2024-05-07T03:30:00Z --lat 36.75 --lon -95.98
    let pils = (option("--pils") ?? "").split(separator: ",").map(String.init)
    guard let start = WxDate.iso(option("--start")), let end = WxDate.iso(option("--end")), !pils.isEmpty else {
        print("usage: iem --pils TORTSA,SVSTSA --start ISO --end ISO --lat .. --lon .. [--settings f.json] [--quiet]"); exit(1)
    }
    let lat = Double(option("--lat") ?? "") ?? 35.22
    let lon = Double(option("--lon") ?? "") ?? -97.44
    let quiet = args.contains("--quiet")
    var settings = loadSettings(option("--settings"))
    var p = settings.activeProfile
    p.location.mode = .fixed
    p.location.fixedPoint = GeoPoint(lat: lat, lon: lon)
    p.startupSummary = false
    settings.activeProfile = p
    let monitor = StormMonitor(settings: settings)
    if let tz = option("--tz").flatMap(TimeZone.init(identifier:)) { await monitor.setTimeZone(tz) }
    let products = try await IEMArchive.fetch(pils: pils, start: start, end: end)
    let messages = products.flatMap { NWSTextProduct.parse($0) }.filter { ($0.sent ?? .distantPast) >= start && ($0.sent ?? .distantFuture) <= end }
    print("Replaying \(messages.count) messages from \(products.count) products at \(lat), \(lon)\n")
    _ = await monitor.process(alerts: [], now: start.addingTimeInterval(-60))
    let f = DateFormatter()
    f.dateFormat = "HH:mm'Z'"
    f.timeZone = TimeZone(identifier: "UTC")
    for step in EventReplay.steps(messages) {
        let out = await monitor.process(alerts: step.active, now: step.time.addingTimeInterval(30))
        if !quiet {
            for m in step.issued { print("  · \(f.string(from: step.time)) \(m.awipsID ?? "") \(m.event) \(m.primaryVTEC?.action.rawValue ?? "-") \(m.primaryVTEC?.eventKey ?? "")") }
        }
        printAnnouncements(out)
    }

case "offices":
    // Newest products from the NWS offices around a point:  offices --lat 35.22 --lon -97.44 [--radius 100]
    let lat = Double(option("--lat") ?? "") ?? 35.22
    let lon = Double(option("--lon") ?? "") ?? -97.44
    var settings = AppSettings.defaults
    settings.general.officeFeed.radiusMiles = Double(option("--radius") ?? "") ?? 100
    var p = settings.activeProfile
    p.location.mode = .fixed
    p.location.fixedPoint = GeoPoint(lat: lat, lon: lon)
    settings.activeProfile = p
    let monitor = StormMonitor(settings: settings)
    _ = await monitor.pollOfficeFeed()
    print("Offices: \(await monitor.feedOffices.joined(separator: ", "))\n")
    let f = DateFormatter()
    f.dateFormat = "MM/dd HH:mm"
    for item in await monitor.officeProducts.prefix(25) {
        print("\(f.string(from: item.issued)) \(item.office) \(item.code)  \(item.title ?? item.name)")
        if let s = item.summary { print("      \(s.prefix(220))") }
    }

case "chasers":
    // Who's live / latest streams:  chasers [--key YOUTUBE_API_KEY]
    var cs = ChaserSettings()
    cs.youtubeAPIKey = option("--key") ?? ""
    let monitor = ChaserMonitor(settings: cs)
    _ = await monitor.refresh()
    for st in await monitor.ordered {
        let v = st.live ?? st.upcoming ?? st.videos.first ?? st.latestShort
        let status = st.live != nil ? "LIVE" : (st.upcoming != nil ? "SOON" : "    ")
        print("\(status) \(st.chaser.name.padding(toLength: 18, withPad: " ", startingAt: 0)) \(v.map { "\($0.title.prefix(70)) (\($0.published.formatted(date: .abbreviated, time: .omitted)))" } ?? (st.lastError ?? "-"))")
        if let pos = st.position { print("     SpotterNetwork: \(pos.point.lat), \(pos.point.lon) \(pos.time.map { "\($0)" } ?? "")") }
    }
    let spotters = await monitor.spotters
    print("\n\(spotters.count) SpotterNetwork positions, \(spotters.filter(\.hasStream).count) with a stream link")

case "hwo":
    // Read a hazardous weather outlook the way the radio would:  hwo --office TSA [--zone OKZ060]  or  hwo --file HWOTSA.txt
    let office = (option("--office") ?? "TSA").uppercased()
    let zones = Set((option("--zone") ?? "").split(separator: ",").map(String.init))
    let text: String
    if let file = option("--file") {
        text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
    } else {
        let client = WeatherClient()
        guard let ref = try await client.products(type: "HWO", location: office).first else { print("\(office) has no recent text HWO."); exit(0) }
        text = try await client.productText(id: ref.id)
    }
    let hwo = HazardousWeatherOutlook.parse(text, office: office, id: "cli", issued: Date())
    let name = StormMonitor.officeName(from: text) ?? office
    print("\(hwo.segments.count) part(s); spotter activation: \(hwo.segment(for: zones)?.spotterActivation ?? false)\n")
    print("ON ISSUE:  \(hwo.summary(for: zones, officeName: name))\n")
    print("READ:      \(hwo.spoken(for: zones, officeName: name))")

default:
    print("""
    stormradio-cli commands:
      defaults                                  print default settings JSON
      simulate --lat 35.2 --lon -97.4 [--radius 150] [--minutes 10] [--settings f.json]
      phrase <alerts.json> [--lat --lon]        compose text for each alert in a saved NWS feed
      replay <snap1.json> <snap2.json> ...      feed saved snapshots in order
      iem --pils TORTSA,SVSTSA --start ISO --end ISO --lat .. --lon .. [--tz America/Chicago]
                                                replay a past event from the IEM text archive
      hwo --office TSA [--zone OKZ060] [--file f.txt]   read a hazardous weather outlook
    """)
}
