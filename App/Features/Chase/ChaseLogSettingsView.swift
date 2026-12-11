import SwiftUI
import UniformTypeIdentifiers
import ChaseKit
import ChaseLogCore

/// Settings › Chase log (also the gear button on My chase).
struct ChaseLogSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @EnvironmentObject var model: AppModel
    @ObservedObject private var log = ChaseLog.shared
    @State private var newHomeName = ""
    @State private var importing = false
    @State private var importResult: String?

    var body: some View {
        let s = services.binding(ChaseLogSettings.self)
        Form {
            homes(s)
            Section {
                Toggle("Start a chase by itself", isOn: s.autoStart)
                if s.wrappedValue.autoStart {
                    TextField("Only with radio profiles named like", text: s.autoStartProfileContains)
                    Stepper(s.wrappedValue.autoStopMinutes == 0 ? "Never end it by itself"
                            : "End after \(s.wrappedValue.autoStopMinutes) min back home",
                            value: s.autoStopMinutes, in: 0...120, step: 5)
                }
            } header: {
                Text("Automatic chases")
            } footer: {
                Text("Starts when you leave the home area with monitoring on" + (s.wrappedValue.autoStartProfileContains.isEmpty ? "" : " and a radio profile whose name contains “\(s.wrappedValue.autoStartProfileContains)”") + ". If you end a chase by hand away from home, it won't start again until you've been home.")
            }
            marks(s)
            Section("Chase log") {
                Stepper("Storm reports within \(Fmt.number(s.wrappedValue.reportRadiusMiles, digits: 0)) mi of your route",
                        value: s.reportRadiusMiles, in: 2...50, step: 1)
            }
            Section {
                Toggle("Fatigue reminders", isOn: s.fatigueReminders)
                Stepper("Warn after \(Fmt.number(s.wrappedValue.awakeWarnHours, digits: 0)) hours awake", value: s.awakeWarnHours, in: 8...24, step: 1)
                Stepper("Break every \(Fmt.number(s.wrappedValue.breakEveryHours, digits: 1)) hours of driving", value: s.breakEveryHours, in: 1...5, step: 0.5)
                Stepper("Drive-home speed \(Fmt.number(s.wrappedValue.driveHomeMph, digits: 0)) mph", value: s.driveHomeMph, in: 35...75, step: 5)
            } header: {
                Text("Fatigue")
            } footer: {
                Text("Spoken through the radio's voice. Drive-home time uses straight-line distance × 1.25 at this speed.")
            }
            Section("Winter") {
                Stepper("Warm-up reminder after \(s.wrappedValue.outsideReminderMinutes) min (when frostbite isn't likely)",
                        value: s.outsideReminderMinutes, in: 5...60, step: 5)
            }
            signal(s)
        }
        .navigationTitle("Chase log")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data]) { result in
            guard case .success(let url) = result else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url) { importResult = log.importSignal(data) }
        }
    }

    // MARK: Homes

    @ViewBuilder private func homes(_ s: Binding<ChaseLogSettings>) -> some View {
        Section {
            ForEach(s.wrappedValue.homes) { h in
                LabeledContent(h.name, value: String(format: "%.2f, %.2f", h.lat, h.lon))
            }
            .onDelete { idx in s.wrappedValue.homes.remove(atOffsets: idx) }
            HStack {
                TextField("Name (like Grand Forks)", text: $newHomeName)
                Button("Add where I am") { addHome(s) }
                    .disabled(newHomeName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Stepper("Home area: \(Fmt.number(s.wrappedValue.homeRadiusMiles, digits: 0)) mi", value: s.homeRadiusMiles, in: 2...60, step: 1)
        } header: {
            Text("Home bases")
        } footer: {
            Text("Used for “miles from home”, the drive-home check and automatic chases. Rounded to about a mile and kept only on this device.")
        }
    }

    private func addHome(_ s: Binding<ChaseLogSettings>) {
        let name = newHomeName.trimmingCharacters(in: .whitespaces)
        guard let p = log.currentPoint(maxAge: 3600) ?? model.currentReferencePoint.map({ TrackPoint(time: Date(), lat: $0.lat, lon: $0.lon) }) else {
            model.location.requestOnce()
            return
        }
        // Two decimals ≈ half a mile: enough for "home area", not a street address.
        let h = HomePlace(name: name, lat: (p.lat * 100).rounded() / 100, lon: (p.lon * 100).rounded() / 100)
        s.wrappedValue.homes.append(h)
        newHomeName = ""
    }

    // MARK: Marks

    @ViewBuilder private func marks(_ s: Binding<ChaseLogSettings>) -> some View {
        Section {
            Toggle("Keyboard and remote keys mark", isOn: s.keyboardMarks)
            Toggle("Volume buttons mark", isOn: s.volumeMarks)
            Toggle("Say “Marked”", isOn: s.speakMarks)
            Toggle("Ask for a label after a mark", isOn: s.askLabelAfterMark)
            if log.markSources.keyboardConnected {
                Label("A keyboard or remote is connected", systemImage: "keyboard").foregroundStyle(.green)
            }
        } header: {
            Text("Marking")
        } footer: {
            Text("""
            Keys: Return, Enter, space, Page Up/Down and the arrow keys mark while this app is on screen (Bluetooth page-turner pedals and many shutter remotes send these). \
            Volume: a camera shutter remote usually sends volume up. This watches for any volume change while the app is open; the volume really changes by one step, so leave it off unless you use a remote that way.
            """)
        }
        Section {
            Text("""
            1. Open the Shortcuts app and tap +.
            2. Add the action “Mark it” (search for Ultimate Chase).
            3. Name the shortcut “Mark it”.
            On iPhone 16 Pro you can put it on the Action Button (Settings › Action Button › Shortcut). Then say “Hey Siri, mark it” or press the button. It works with the app in the background, and the radio keeps playing.
            """)
            .font(.callout)
        } header: {
            Text("Siri and the Action Button")
        }
    }

    // MARK: Signal

    private func signalFiles() -> [URL] {
        let all = log.store.signal(from: .distantPast, to: Date())
        let dir = ChaseLog.exportFolder()
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone"
        let day = Date().formatted(.iso8601.year().month().day())
        let url = dir.appendingPathComponent("signal-\(device)-\(day).json")
        guard let data = try? SignalLog.encodeFile(all), (try? data.write(to: url)) != nil else { return [] }
        let csvURL = dir.appendingPathComponent("signal-\(device)-\(day).csv")
        try? SignalLog.csv(all).data(using: .utf8)?.write(to: csvURL)
        return [url, csvURL]
    }

    @ViewBuilder private func signal(_ s: Binding<ChaseLogSettings>) -> some View {
        Section {
            Toggle("Log cell signal", isOn: s.signalLogging)
            if s.wrappedValue.signalLogging {
                Stepper("Test every \(Fmt.number(s.wrappedValue.signalEveryMiles, digits: 1)) mi", value: s.signalEveryMiles, in: 0.2...5, step: 0.2)
                Stepper("…or every \(Fmt.number(s.wrappedValue.signalEveryMinutes, digits: 0)) min parked", value: s.signalEveryMinutes, in: 1...30, step: 1)
            }
            Toggle("Include signal in chase exports", isOn: s.exportIncludeSignal)
            LabeledContent("Saved signal data", value: ByteCountFormatter.string(fromByteCount: log.store.signalSizeBytes(), countStyle: .file))
            ExportButtons(label: "Export signal data") { signalFiles() }
            Button("Import signal from the other device", systemImage: "square.and.arrow.down") { importing = true }
            if let importResult { Text(importResult).font(.callout).foregroundStyle(.secondary) }
        } header: {
            Text("Cell signal")
        } footer: {
            Text("While a chase is running (or you're driving), the app notes whether the connection worked, how fast a tiny test took, and the network type (LTE, 5G…). iOS doesn't let apps read signal bars. Each test is under 1 KB; tests are half as often with Data Saver on. Feeds the dead-zone map layer.")
        }
    }
}
