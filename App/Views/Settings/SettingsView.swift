import SwiftUI
import UIKit
import UniformTypeIdentifiers
import StormRadioCore
import ChaseKit

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Active profile", selection: Binding(get: { model.settings.activeProfileID }, set: { model.switchProfile(to: $0) })) {
                        ForEach(model.settings.profiles) { p in Text(p.name).tag(p.id) }
                    }
                    NavigationLink { ProfilesView() } label: { Label("Manage profiles", systemImage: "person.2") }
                } header: {
                    Text("Profile")
                } footer: {
                    Text("Everything below \"This profile\" is saved per profile. Switch profiles from the Radio tab too.")
                }

                Section("This profile: \(model.profile.name)") {
                    ProfileSettingsLinks(profile: model.activeProfileBinding)
                }

                Section("Sounds & testing") {
                    NavigationLink { SoundsView() } label: { Label("Sounds (add your own)", systemImage: "music.note.list") }
                    NavigationLink { TestAlertsView() } label: { Label("Test alerts", systemImage: "play.rectangle") }
                    NavigationLink { ReplayListView() } label: { Label("Replay a real past event", systemImage: "clock.arrow.circlepath") }
                }

                ChaseSettingsSection()

                Section("App") {
                    NavigationLink { UpdatesView() } label: {
                        HStack {
                            Label("App updates", systemImage: "arrow.down.app")
                            if model.updates.updateAvailable { Spacer(); Pill(text: "New", color: .green) }
                        }
                    }
                    NavigationLink { ScannerSettingsView() } label: { Label("Scanners", systemImage: "antenna.radiowaves.left.and.right") }
                    NavigationLink { ChaserSettingsView() } label: { Label("Chasers & streams", systemImage: "video") }
                    NavigationLink { RadioFrequenciesView() } label: { Label("Radio frequencies (NOAA, ham, GMRS)", systemImage: "radio") }
                    NavigationLink { OfficeFeedSettingsView() } label: { Label("NWS office feed", systemImage: "building.columns") }
                    NavigationLink { CustomLinksView() } label: { Label("My links", systemImage: "link") }
                    NavigationLink { DisplaySettingsView() } label: { Label("Home screen, flash & ticker", systemImage: "rectangle.grid.2x2") }
                    NavigationLink { DataSettingsView() } label: {
                        HStack {
                            Label("Data use & polling", systemImage: "arrow.triangle.2.circlepath.circle")
                            if model.savingData { Spacer(); Pill(text: "Saving", color: .green) }
                        }
                    }
                    NavigationLink { ImportExportView() } label: { Label("Import / export settings", systemImage: "square.and.arrow.up.on.square") }
                    NavigationLink { SourceStatusView() } label: { Label("Source status", systemImage: "checkmark.seal") }
                    NavigationLink { AboutView() } label: { Label("Help & about", systemImage: "questionmark.circle") }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// The per-profile settings pages (also used when editing a non-active profile).
struct ProfileSettingsLinks: View {
    @Binding var profile: Profile

    var body: some View {
        NavigationLink { LocationAreaView(profile: $profile) } label: { Label("Location & area", systemImage: "location.viewfinder") }
        NavigationLink { AlertRulesView(profile: $profile) } label: { Label("Warnings & watches", systemImage: "exclamationmark.triangle") }
        NavigationLink { MessageBuilderView(profile: $profile) } label: { Label("Message builder", systemImage: "text.badge.plus") }
        NavigationLink { WordingView(options: $profile.phrasing) } label: { Label("Wording", systemImage: "textformat") }
        NavigationLink { UpdatesSettingsView(updates: $profile.updates) } label: { Label("Updates, cancels & entering warnings", systemImage: "arrow.triangle.2.circlepath") }
        NavigationLink { PathSettingsView(path: $profile.path) } label: { Label("Storm path alerts", systemImage: "arrow.right.to.line.compact") }
        NavigationLink { ReportsSettingsView(reports: $profile.reports) } label: { Label("Storm reports", systemImage: "person.wave.2") }
        // Spec 12 hook: the new announcement types (storm tracks, ground blizzard, lightning, driving alerts...).
        NavigationLink { RadioPlusProfileView(profile: $profile) } label: { Label("New announcements (tracks, lightning, driving...)", systemImage: "dot.radiowaves.left.and.right") }
        NavigationLink { SPCSettingsView(spc: $profile.spc) } label: { Label("SPC: MDs, watches, outlooks", systemImage: "doc.text.magnifyingglass") }
        NavigationLink { AFDSettingsView(afd: $profile.afd, hwo: $profile.hwo) } label: { Label("Forecast discussions & outlook", systemImage: "text.book.closed") }
        NavigationLink { VoiceSettingsView(voice: $profile.voice) } label: { Label("Voice & sounds", systemImage: "speaker.wave.2") }
        NavigationLink { InterruptSettingsView(interrupts: $profile.interrupts) } label: { Label("Priorities & interruptions", systemImage: "exclamationmark.bubble") }
        Toggle("Summary when monitoring starts", isOn: $profile.startupSummary)
        IntStepper(title: "Sunset reminder (0 = off)", value: $profile.sunsetReminderMinutes, range: 0...120, step: 15, unit: " min before")
    }
}

// MARK: - Profiles

struct ProfilesView: View {
    @EnvironmentObject var model: AppModel
    @State private var exportURL: URL?

    var body: some View {
        List {
            Section {
                ForEach(model.settings.profiles) { p in
                    NavigationLink {
                        ProfileEditView(id: p.id)
                    } label: {
                        HStack {
                            Text(p.name)
                            Spacer()
                            if p.id == model.settings.activeProfileID { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        }
                    }
                    .swipeActions {
                        if model.settings.profiles.count > 1 {
                            Button(role: .destructive) { delete(p.id) } label: { Label("Delete", systemImage: "trash") }
                        }
                        Button { duplicate(p) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }.tint(.blue)
                    }
                }
                .onMove { from, to in model.settings.profiles.move(fromOffsets: from, toOffset: to) }
            } footer: {
                Text("Swipe a profile to duplicate or delete it. Profiles are presets: Chase, Home, a quiet one, overnight…")
            }
            Section("Add a profile from a template") {
                Button("Chase (GPS, everything convective)") { add(.chase) }
                Button("Home (fixed point)") { add(.home) }
                Button("Quiet (tones, speech for tornadoes)") { add(.quiet) }
                Button("Overnight (life-threatening only)") { add(.overnight) }
            }
        }
        .navigationTitle("Profiles")
        .toolbar { EditButton() }
    }

    private func add(_ template: Profile) {
        var p = template
        p.id = UUID().uuidString
        p.name = uniqueName(template.name)
        model.settings.profiles.append(p)
    }

    private func duplicate(_ p: Profile) {
        var c = p
        c.id = UUID().uuidString
        c.name = uniqueName(p.name + " copy")
        model.settings.profiles.append(c)
    }

    private func delete(_ id: String) {
        guard model.settings.profiles.count > 1 else { return }
        if id == model.settings.activeProfileID, let other = model.settings.profiles.first(where: { $0.id != id }) {
            model.switchProfile(to: other.id)
        }
        model.settings.profiles.removeAll { $0.id == id }
    }

    private func uniqueName(_ base: String) -> String {
        var name = base
        var n = 2
        while model.settings.profiles.contains(where: { $0.name == name }) { name = "\(base) \(n)"; n += 1 }
        return name
    }
}

struct ProfileEditView: View {
    @EnvironmentObject var model: AppModel
    var id: String

    var body: some View {
        let binding = model.binding(for: id)
        Form {
            Section("Name") {
                TextField("Profile name", text: binding.name)
            }
            if id != model.settings.activeProfileID {
                Section {
                    Button("Make this the active profile") { model.switchProfile(to: id) }
                }
            }
            Section("Settings") {
                ProfileSettingsLinks(profile: binding)
            }
            Section {
                if let data = try? SettingsIO.encode(profile: binding.wrappedValue),
                   let url = Storage.exportFile(data, name: "StormRadio-profile-\(safeName(binding.wrappedValue.name)).json") {
                    ShareLink(item: url) { Label("Share just this profile", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .navigationTitle(binding.wrappedValue.name)
    }

    private func safeName(_ s: String) -> String {
        String(s.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }
}

// MARK: - Import / export

struct JSONFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct ImportExportView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var importMode = ImportMode.replace
    @State private var message: String?
    @State private var pending: ImportedSettings?
    @State private var pasted: ImportedSettings?

    enum ImportMode { case replace, addProfiles }

    /// Radio + chase settings in one file. Its "radio" part is a Storm Radio settings file.
    private var bundleData: Data? { try? ChaseSettingsIO.encodeBundle(radio: model.settings, chase: services.chase) }

    var body: some View {
        Form {
            Section {
                if let data = bundleData, let url = Storage.exportFile(data, name: "UltimateChase-settings.json") {
                    ShareLink(item: url) { Label("Share settings file (AirDrop, Messages, Files…)", systemImage: "square.and.arrow.up") }
                }
                Button { showExporter = true } label: { Label("Save settings to Files / iCloud Drive", systemImage: "folder") }
                Button {
                    if let data = bundleData {
                        UIPasteboard.general.string = String(decoding: data, as: UTF8.self)
                        message = "Settings copied to the clipboard."
                    }
                } label: { Label("Copy settings to clipboard", systemImage: "doc.on.doc") }
                if let data = try? SettingsIO.encode(model.settings), let url = Storage.exportFile(data, name: "StormRadio-settings.json") {
                    ShareLink(item: url) { Label("Share radio settings only (Storm Radio format)", systemImage: "dot.radiowaves.left.and.right") }
                }
            } header: {
                Text("Export")
            } footer: {
                Text("The file has every profile and setting, radio and chasing. AirDrop it between your iPhone and iPad. \"Radio settings only\" makes a file Storm Radio and its settings editor web page can open.")
            }

            Section {
                Button { importMode = .replace; showImporter = true } label: { Label("Import and replace all settings", systemImage: "square.and.arrow.down") }
                Button { importMode = .addProfiles; showImporter = true } label: { Label("Import profiles (keep mine)", systemImage: "plus.square.on.square") }
                Button { pasteFromClipboard() } label: { Label("Import from clipboard", systemImage: "doc.on.clipboard") }
            } header: {
                Text("Import")
            } footer: {
                Text("Works with Ultimate Chase files and Storm Radio settings exports (profiles and rules come across; a Storm Radio file leaves your chasing settings alone). Settings missing from an older file are filled in with defaults. Your settings are also saved as settings.json and chase-settings.json in Files > On My iPad > Ultimate Chase.")
            }

            if let m = message {
                Section { Text(m).font(.callout) }
            }

            Section {
                Button("Reset everything to defaults", role: .destructive) {
                    pending = ImportedSettings(kind: .bundle, radio: AppSettings.defaults, chase: ChaseSettings.defaults)
                }
            }
        }
        .navigationTitle("Import / export")
        .fileExporter(isPresented: $showExporter, document: JSONFile(data: bundleData ?? Data()),
                      contentType: .json, defaultFilename: "UltimateChase-settings") { result in
            if case .failure(let e) = result { message = "Export failed: \(e.localizedDescription)" } else { message = "Saved." }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText, .data]) { result in
            switch result {
            case .failure(let e): message = "Import failed: \(e.localizedDescription)"
            case .success(let url): importFile(url)
            }
        }
        .confirmationDialog("Use the copied settings?", isPresented: Binding(get: { pasted != nil }, set: { if !$0 { pasted = nil } }), titleVisibility: .visible) {
            Button("Replace all settings", role: .destructive) {
                if let p = pasted { apply(p) }
                pasted = nil
            }
            if pasted?.radio != nil {
                Button("Add / update profiles only") {
                    if let p = pasted { addProfiles(p) }
                    pasted = nil
                }
            }
        }
        .confirmationDialog("Replace all settings?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Replace", role: .destructive) {
                if let p = pending { apply(p) }
                pending = nil
            }
        }
    }

    private func apply(_ imported: ImportedSettings) {
        var parts: [String] = []
        if let radio = imported.radio {
            model.replaceSettings(radio)
            parts.append("\(radio.profiles.count) radio profiles")
        }
        if let chase = imported.chase {
            services.chase = chase
            parts.append("chasing settings")
        }
        let from = imported.kind == .stormRadio ? " from a Storm Radio file" : ""
        message = "Settings replaced\(from): \(parts.joined(separator: " and "))."
    }

    private func addProfiles(_ imported: ImportedSettings) {
        guard let radio = imported.radio else {
            message = "That file has no radio profiles."
            return
        }
        model.replaceSettings(SettingsIO.mergeProfiles(from: radio, into: model.settings))
        message = "Added/updated \(radio.profiles.count) profile(s)."
    }

    private func pasteFromClipboard() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            message = "The clipboard is empty. Press \"Copy settings\" in the settings editor first."
            return
        }
        do {
            pasted = try ChaseSettingsIO.importAny(Data(text.utf8))
        } catch {
            message = error.localizedDescription
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let imported = try ChaseSettingsIO.importAny(data)
            switch importMode {
            case .replace:
                pending = imported
            case .addProfiles:
                addProfiles(imported)
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Data sources

struct DataSettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Data Saver", selection: $model.settings.general.data.saver) {
                    ForEach(DataSaverMode.allCases, id: \.self) { m in Text(m.label).tag(m) }
                }
                LabeledContent("Now", value: "\(model.savingData ? "Saving" : "Normal") · \(model.network.description)")
                Toggle("NWS office feed in the background", isOn: $model.settings.general.data.officeFeedInBackground)
                Toggle("New chaser frames on every check", isOn: $model.settings.general.data.autoFrames)
            } header: {
                Text("Data Saver")
            } footer: {
                Text("Alerts are never slowed down. While saving: storm reports every 2+ min, SPC products every 5+ min, forecast discussions every 15+ min, chaser checks every 10+ min, and stream frames only when you open the Chasers tab or tap New frames. iOS Low Data Mode always counts as saving.\n\nThings you aren't looking at don't load at all: the NWS office feed (unless it's on in the background; damage surveys are still checked every 15 min when they're announced), chaser frames, and spotter positions (only while the map shows them).")
            }
            Section {
                TextField("Email or website (optional)", text: $model.settings.general.contactInfo)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Contact for NWS")
            } footer: {
                Text("The National Weather Service asks apps to identify themselves. This is only sent to api.weather.gov in the User-Agent header.")
            }
            Section {
                IntStepper(title: "NWS alerts", value: $model.settings.general.alertPollSeconds, range: 15...300, step: 5, unit: " s")
                IntStepper(title: "Storm reports", value: $model.settings.general.reportPollSeconds, range: 30...600, step: 15, unit: " s")
                IntStepper(title: "SPC products", value: $model.settings.general.productPollSeconds, range: 60...900, step: 30, unit: " s")
                IntStepper(title: "Forecast discussions", value: $model.settings.general.afdPollSeconds, range: 120...1800, step: 60, unit: " s")
                Toggle("Only download my state + neighbors", isOn: $model.settings.general.limitToNearbyStates)
            } header: {
                Text("How often to check")
            } footer: {
                Text("Limiting to nearby states saves a lot of cellular data. Turn it off if you monitor a custom area far from where you are.")
            }
            Section {
                SecureField("mPING API token", text: $model.settings.general.mpingAPIKey)
                Link("Request a free mPING API token", destination: URL(string: "https://mping.ou.edu/mping/api/v2/")!)
            } header: {
                Text("mPING")
            } footer: {
                Text("mPING reports need a token. Turn mPING on per profile under Storm reports.")
            }
            Section {
                Toggle("Post iOS notifications", isOn: $model.settings.general.postNotifications)
                Toggle("Keep app alive with silent audio", isOn: $model.settings.general.keepAliveAudio)
                Toggle("Keep screen on while monitoring", isOn: $model.settings.general.keepScreenOn)
                IntStepper(title: "Warn if no data for (0 = off)", value: $model.settings.general.connectionWarningMinutes, range: 0...30, unit: " min")
            } header: {
                Text("Background")
            } footer: {
                Text("While monitoring, location updates keep the app running in the background. If iOS still suspends it (e.g. with a fixed location), turn on silent audio. The no-data warning tells you when lost signal means you could miss a warning.")
            }
            Section("Location permission") {
                LabeledContent("Status", value: model.location.authorizationText)
                Button("Allow \"Always\" location") { model.location.requestAlways() }
            }
        }
        .navigationTitle("Data use & polling")
    }
}

struct SourceStatusView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        List {
            if !model.sourceStatus.isEmpty {
                Section {
                    LabeledContent("Warnings come from", value: model.alertSource == .backup
                                   ? "Backup: Iowa Environmental Mesonet" : "N W S (api.weather.gov)")
                    if let p = model.alertProblem { Text(p.text).font(.callout).foregroundStyle(.orange) }
                } header: {
                    Text("Alerts source")
                } footer: {
                    Text("When the N W S alert server isn't answering, tornado, severe thunderstorm, flash flood and snow squall warnings come from the Iowa Environmental Mesonet's copy until it's back. The copy doesn't have blizzard, winter storm, ice storm, wind or cold warnings, watches or advisories: the ones already known stay until their end time, and new ones wait for the N W S.")
                }
            }
            if model.sourceStatus.isEmpty { Text("Start monitoring to see source status.").foregroundStyle(.secondary) }
            ForEach(model.sourceStatus.keys.sorted(), id: \.self) { k in
                let s = model.sourceStatus[k]!
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: s.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(s.ok ? .green : .orange)
                        Text(k).font(.headline)
                        Spacer()
                        Text("\(s.itemCount)").foregroundStyle(.secondary)
                    }
                    if let t = s.lastSuccess { Text("Last success \(t.ago)").font(.caption).foregroundStyle(.secondary) }
                    if let e = s.lastError { Text(e).font(.caption).foregroundStyle(.orange) }
                }
            }
            if let info = model.pointInfo {
                Section("Your NWS location") {
                    LabeledContent("Office", value: info.cwa)
                    LabeledContent("County", value: info.countyUGC ?? "–")
                    LabeledContent("Zone", value: info.zoneUGC ?? "–")
                    LabeledContent("Near", value: "\(info.city ?? "–"), \(info.state ?? "")")
                }
            }
        }
        .navigationTitle("Source status")
    }
}

struct AboutView: View {
    var body: some View {
        List {
            Section("How it works") {
                Text("The radio checks the National Weather Service, SPC, NWS storm reports (via Iowa Environmental Mesonet), SpotterNetwork and mPING, then reads only what matters to you, based on the active profile.")
                Text("Warnings are tracked across updates, so you hear when one is upgraded, gets new hail or wind info, a tornado is observed, it's extended, part of it is cancelled, or it expires.")
                Text("Distances are measured to the nearest edge of the warning (change that in Wording). \"In path\" alerts use the storm motion in the NWS warning.")
            }
            Section("Background use") {
                Text("Keep monitoring on and leave the app running (it can be in the background or the phone locked). Speech plays through CarPlay or Bluetooth like a navigation app. Force-quitting the app stops it.")
            }
            Section("Data sources") {
                Link("api.weather.gov", destination: URL(string: "https://www.weather.gov/documentation/services-web-api")!)
                Link("Storm Prediction Center", destination: URL(string: "https://www.spc.noaa.gov")!)
                Link("Iowa Environmental Mesonet", destination: URL(string: "https://mesonet.agron.iastate.edu")!)
                Link("SpotterNetwork", destination: URL(string: "https://www.spotternetwork.org")!)
                Link("mPING", destination: URL(string: "https://mping.ou.edu")!)
            }
            Section {
                Text("Not an official warning system. Always have more than one way to get warnings.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Help & about")
    }
}
