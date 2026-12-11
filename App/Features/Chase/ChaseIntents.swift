import AppIntents
import ChaseLogCore

// Siri / Shortcuts / Action Button actions for the chase log (spec 06). They show up in the Shortcuts app under
// "Ultimate Chase". To get "Hey Siri, mark it": make a shortcut named "Mark it" with the "Mark it" action. On the
// iPhone 16 Pro: Settings › Action Button › Shortcut › that shortcut. Marks are saved without opening the app.

/// Labels offered in the Mark it action.
enum MarkLabelOption: String, AppEnum {
    case tornado, funnel, wallCloud, structure, lightning, hail, damage, sprite, groundBlizzard, funny

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Mark label"
    static var caseDisplayRepresentations: [MarkLabelOption: DisplayRepresentation] = [
        .tornado: "Tornado", .funnel: "Funnel", .wallCloud: "Wall cloud", .structure: "Structure", .lightning: "Lightning",
        .hail: "Hail", .damage: "Damage", .sprite: "Sprite", .groundBlizzard: "Ground blizzard", .funny: "Funny",
    ]

    var label: String {
        switch self {
        case .wallCloud: return "wall cloud"
        case .groundBlizzard: return "ground blizzard"
        default: return rawValue
        }
    }
}

struct MarkItIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark it"
    static var description = IntentDescription("Marks this moment in the chase log: the exact time, where you are and which way you're going.")
    static var openAppWhenRun = false

    @Parameter(title: "Label")
    var label: MarkLabelOption?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let log = ChaseLog.shared
        let m = log.mark(source: .shortcut, label: label?.label)
        if m.lat == nil {
            // Give GPS a few seconds (the shortcut can run with the app closed).
            for _ in 0..<8 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if log.marks.first(where: { $0.id == m.id })?.lat != nil { break }
            }
        }
        let time = m.time.formatted(date: .omitted, time: .standard)
        return .result(dialog: IntentDialog(stringLiteral: "Marked at \(time)."))
    }
}

struct StartChaseIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a chase"
    static var description = IntentDescription("Starts the chase log (and the radio's monitoring, which records the GPS track).")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let log = ChaseLog.shared
        if log.openChase != nil { return .result(dialog: "A chase is already going.") }
        log.startChase()
        return .result(dialog: "Chase started.")
    }
}

struct EndChaseIntent: AppIntent {
    static var title: LocalizedStringResource = "End the chase"
    static var description = IntentDescription("Ends the open chase in the chase log.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let log = ChaseLog.shared
        guard log.openChase != nil else { return .result(dialog: "No chase is open.") }
        log.endChase()
        return .result(dialog: "Chase ended.")
    }
}

struct DriveHomeCheckIntent: AppIntent {
    static var title: LocalizedStringResource = "Drive home check"
    static var description = IntentDescription("Says how long the drive home is and how long you've been up.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        ChaseLog.shared.headingHomeCheck()
        return .result(dialog: IntentDialog(stringLiteral: ChaseLog.shared.homeCheck ?? ""))
    }
}
