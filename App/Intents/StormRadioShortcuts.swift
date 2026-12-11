import AppIntents
import StormRadioCore

// Hands-free control while driving: "Hey Siri, repeat the last alert in Storm Radio".
// These also show up in the Shortcuts app and can be put on the Action Button or a Control Center button.

struct RepeatLastIntent: AppIntent {
    static var title: LocalizedStringResource = "Repeat last alert"
    static var description = IntentDescription("Storm Radio repeats the last thing it said.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.speech.repeatLast()
        return .result()
    }
}

struct StopTalkingIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop talking"
    static var description = IntentDescription("Storm Radio stops what it's saying and clears the queue.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.speech.stopAll()
        return .result()
    }
}

struct NearbyAlertsIntent: AppIntent {
    static var title: LocalizedStringResource = "Read nearby alerts"
    static var description = IntentDescription("Storm Radio reads the alerts in your area (and starts monitoring if it's off).")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        let model = AppModel.shared
        if model.monitoring { model.readNearby() } else { model.startMonitoring() }
        return .result()
    }
}

struct StartMonitoringIntent: AppIntent {
    static var title: LocalizedStringResource = "Start monitoring"
    static var description = IntentDescription("Turns Storm Radio on.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.startMonitoring()
        return .result()
    }
}

struct StopMonitoringIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop monitoring"
    static var description = IntentDescription("Turns Storm Radio off.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.stopMonitoring()
        return .result()
    }
}

struct ReadOutlookIntent: AppIntent {
    static var title: LocalizedStringResource = "Read the day 1 outlook"
    static var description = IntentDescription("Storm Radio reads today's SPC convective outlook for where you are.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.readOutlook(day: 1)
        return .result()
    }
}

struct StopScannerIntent: AppIntent {
    static var title: LocalizedStringResource = "Stop the scanner"
    static var description = IntentDescription("Stops scanner audio playing in Storm Radio.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.scanner.stopAll()
        return .result()
    }
}

struct PlayLineupIntent: AppIntent {
    static var title: LocalizedStringResource = "Play my scanner lineup"
    static var description = IntentDescription("Starts your usual scanner feeds together in the mixer (Broadcastify Premium or direct streams).")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = AppModel.shared
        let g = model.settings.general.scanner
        let feeds = g.lineup.compactMap { url in g.favorites.first { $0.url == url } }
        guard !feeds.isEmpty else {
            return .result(dialog: "You haven't picked a usual lineup yet. Mark saved feeds with the list button on the Scanners page.")
        }
        model.scanner.playLineup(feeds)
        return .result(dialog: "Playing your scanners.")
    }
}

/// EMS, fire, police… for "EMS first".
enum ScannerTypeOption: String, AppEnum {
    case ems, fire, police, skywarn, weather

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Scanner type"
    static var caseDisplayRepresentations: [ScannerTypeOption: DisplayRepresentation] = [
        .ems: "EMS", .fire: "Fire", .police: "Police", .skywarn: "Skywarn", .weather: "Weather",
    ]

    var category: FeedCategory { FeedCategory(rawValue: rawValue) ?? .ems }
}

struct ScannerFirstIntent: AppIntent {
    static var title: LocalizedStringResource = "Put a scanner type first"
    static var description = IntentDescription("Reorders the scanner mixer so that type (EMS, fire, police…) talks over the others.")
    static var openAppWhenRun = false

    @Parameter(title: "Type")
    var type: ScannerTypeOption

    init() {}

    init(type: ScannerTypeOption) {
        self.type = type
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let scanner = AppModel.shared.scanner
        guard !scanner.channels.isEmpty else { return .result(dialog: "No scanner feeds are playing.") }
        scanner.prioritize(type.category)
        return .result(dialog: "\(type.category.label) first.")
    }
}

struct StormRadioShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RepeatLastIntent(), phrases: [
            "Repeat the last alert in \(.applicationName)",
            "\(.applicationName) repeat that",
            "Repeat \(.applicationName)",
        ], shortTitle: "Repeat last", systemImageName: "arrow.counterclockwise")
        AppShortcut(intent: NearbyAlertsIntent(), phrases: [
            "What's near me in \(.applicationName)",
            "Read nearby alerts in \(.applicationName)",
            "\(.applicationName) nearby alerts",
        ], shortTitle: "Nearby alerts", systemImageName: "exclamationmark.triangle")
        AppShortcut(intent: StopTalkingIntent(), phrases: [
            "Stop talking in \(.applicationName)",
            "\(.applicationName) be quiet",
        ], shortTitle: "Stop talking", systemImageName: "speaker.slash")
        AppShortcut(intent: StartMonitoringIntent(), phrases: [
            "Start \(.applicationName)",
            "Turn on \(.applicationName)",
        ], shortTitle: "Start monitoring", systemImageName: "power")
        AppShortcut(intent: StopMonitoringIntent(), phrases: [
            "Turn off \(.applicationName)",
        ], shortTitle: "Stop monitoring", systemImageName: "power.circle")
        AppShortcut(intent: ReadOutlookIntent(), phrases: [
            "Read the outlook in \(.applicationName)",
            "\(.applicationName) outlook",
        ], shortTitle: "Day 1 outlook", systemImageName: "map")
        AppShortcut(intent: StopScannerIntent(), phrases: [
            "Stop the scanner in \(.applicationName)",
        ], shortTitle: "Stop scanner", systemImageName: "antenna.radiowaves.left.and.right.slash")
        AppShortcut(intent: PlayLineupIntent(), phrases: [
            "Play my scanners in \(.applicationName)",
            "\(.applicationName) play my scanners",
        ], shortTitle: "Play my scanners", systemImageName: "play.circle")
        AppShortcut(intent: ScannerFirstIntent(), phrases: [
            "\(\.$type) first in \(.applicationName)",
            "\(.applicationName) \(\.$type) first",
            "Put the scanner type first in \(.applicationName)",
        ], shortTitle: "Scanner type first", systemImageName: "arrow.up.to.line")
    }
}
