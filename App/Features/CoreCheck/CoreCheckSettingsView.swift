import SwiftUI
import ChaseKit
import CoreCheckCore

/// Settings › Chasing › Core check. Every limit stops at the built-in "Stay out" list: stricter only.
struct CoreCheckSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    private var s: Binding<CoreCheckSettings> { services.binding(CoreCheckSettings.self) }

    var body: some View {
        Form {
            Section {
                Stepper("Hail: \(HailWords.inches(s.wrappedValue.limits.hail)) or bigger", value: s.hailInches, in: 0.5...CoreLimits.hail, step: 0.25)
                Stepper("Tornado chance: \(Int(s.wrappedValue.limits.tornado))% or more", value: s.tornadoPercent, in: 1...CoreLimits.tornado)
                Stepper("Warned wind: \(Int(s.wrappedValue.limits.wind)) mph or more", value: s.windMPH, in: 40...CoreLimits.wind, step: 5)
                Stepper("Radar data older than \(Int(s.wrappedValue.limits.oldMinutes)) minutes", value: s.oldMinutes, in: 4...CoreLimits.oldMinutes)
                Toggle("Any core at night", isOn: s.neverAtNight)
                Toggle("Gravel roads", isOn: s.pavedOnly)
            } header: { Text("Stay out for") } footer: {
                Text("You can make these stricter, not looser. A tornado warning, signs of rotation, flash flooding, a dirt road, a hook-side road or no way out always mean \"Stay out\". So does missing warning data or no signal.")
            }
            Section {
                Toggle("Say it when a storm turns to \"Stay out\"", isOn: s.speak)
            } footer: {
                Text("Once per storm, when you're in it, within 5 miles, or your road meets it within 10 minutes. It includes the way out if one was found. Quiet hours and Snooze can hold it. Silence doesn't mean a storm is okay.")
            }
        }
        .navigationTitle("Core check")
    }
}
