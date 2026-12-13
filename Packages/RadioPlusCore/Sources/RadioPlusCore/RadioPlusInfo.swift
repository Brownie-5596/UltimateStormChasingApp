import Foundation
import ChaseKit

/// Module manifest (registered by `App/Features/RadioPlus/RadioPlusModule.swift`).
public enum RadioPlusInfo {
    public static let moduleID = "radioplus"
    public static let settingsPage = "radioplus.settings"
    /// Checks radar cells, stations, the WSSI and engine feeds while the radio is on. Each source keeps its own
    /// interval inside the job (and slows down with Data Saver); the job itself just ticks.
    public static let tickJob = "radioplus.tick"

    public static let manifest = ModuleManifest(
        id: moduleID, name: "Radio additions",
        settingsPages: [SettingsPage(id: settingsPage, title: "Radio additions", systemImage: "dot.radiowaves.left.and.right", order: 5)],
        jobs: [BackgroundJob(id: tickJob, title: "Storm tracks, lightning, ground blizzard", everySeconds: 30, dataUse: .alert)])
}
