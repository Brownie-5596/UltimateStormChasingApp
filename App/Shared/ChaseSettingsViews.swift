import SwiftUI
import ChaseKit

/// The "Ultimate Chase" part of Settings: shared options plus every module's settings pages.
struct ChaseSettingsSection: View {
    @EnvironmentObject var services: ChaseServices

    var body: some View {
        Section {
            Toggle(isOn: $services.chase.display.glanceMode) {
                Label("Big text while driving", systemImage: "textformat.size.larger")
            }
            NavigationLink { TrackSettingsView() } label: { Label("GPS track", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            NavigationLink { OfflineFilesView() } label: { Label("Offline files", systemImage: "externaldrive") }
            NavigationLink { RemoteFeedSettingsView() } label: { Label("Background engine", systemImage: "desktopcomputer") }
            ForEach(services.registry.settingsPages) { entry in
                NavigationLink {
                    services.module(id: entry.moduleID)?.settingsView(entry.page.id) ?? AnyView(Text("Not available"))
                } label: {
                    Label(entry.page.title, systemImage: entry.page.systemImage)
                }
            }
            NavigationLink { ModulesView() } label: { Label("Modules", systemImage: "puzzlepiece.extension") }
        } header: {
            Text("Chasing")
        } footer: {
            Text("Big text makes everything larger and easier to read at a glance. Turn it off when you're parked.")
        }
    }
}

struct TrackSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @State private var size: Int64 = 0
    @State private var days: [String] = []

    var body: some View {
        Form {
            Section {
                Toggle("Save my GPS track", isOn: $services.chase.track.recording)
                Stepper("At most one point every \(Int(services.chase.track.minSeconds)) s", value: $services.chase.track.minSeconds, in: 1...60)
                Stepper("…unless I moved \(Int(services.chase.track.minMeters)) m", value: $services.chase.track.minMeters, in: 5...500, step: 5)
                Picker("Keep", selection: $services.chase.track.keepDays) {
                    Text("Forever").tag(0)
                    Text("1 year").tag(365)
                    Text("90 days").tag(90)
                    Text("30 days").tag(30)
                }
            } footer: {
                Text("One shared track that the chase log, maps and exports read. It records while the radio is on (that's when the app follows your location). The track stays on this device.")
            }
            Section("Saved") {
                LabeledContent("Days with a track", value: "\(days.count)")
                LabeledContent("Space used", value: OfflineStore.sizeText(size))
                if let last = services.track.last {
                    LabeledContent("Last point", value: last.time.ago)
                }
            }
        }
        .navigationTitle("GPS track")
        .onAppear {
            size = services.track.sizeBytes()
            days = services.track.days()
        }
    }
}

struct OfflineFilesView: View {
    @EnvironmentObject var services: ChaseServices
    @State private var items: [OfflineItem] = []

    var body: some View {
        List {
            Section {
                Toggle("Big downloads on Wi-Fi only", isOn: $services.chase.offline.wifiOnly)
            } footer: {
                Text("Your phone's hotspot counts as cellular here. Alerts are never held back.")
            }
            Section {
                if items.isEmpty {
                    Text("Nothing downloaded yet. Map files and the last copy of each feed show up here.").foregroundStyle(.secondary)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.title).font(.headline)
                        Text(detail(item))
                            .font(.caption).foregroundStyle(.secondary)
                        Text(item.module).font(.caption2).foregroundStyle(.tertiary)
                    }
                    .swipeActions {
                        Button(role: .destructive) { services.deleteOffline(item) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            } header: {
                Text("Downloaded · \(OfflineStore.sizeText(items.reduce(0) { $0 + $1.sizeBytes }))")
            } footer: {
                Text("Swipe left on a file to delete it.")
            }
        }
        .navigationTitle("Offline files")
        .onAppear { items = services.offline.items() }
        .onChange(of: services.offlineRevision) { _, _ in items = services.offline.items() }
    }

    private func detail(_ item: OfflineItem) -> String {
        var parts = [OfflineStore.sizeText(item.sizeBytes), OfflineStore.ageText(since: item.savedAt)]
        if let region = item.meta?.region { parts.append(region) }
        return parts.joined(separator: " · ")
    }
}

struct RemoteFeedSettingsView: View {
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var engine = EngineConnection.shared
    @State private var key = KeychainStore.get(EngineKeys.appKey) ?? ""
    @State private var topic = KeychainStore.get(EngineKeys.backupTopic) ?? ""
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                TextField("Feed address (https://…)", text: $services.chase.remoteFeeds.baseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("App key", text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: key) { _, v in KeychainStore.set(v.trimmingCharacters(in: .whitespacesAndNewlines), for: EngineKeys.appKey) }
                Stepper("Check every \(services.chase.remoteFeeds.pollSeconds / 60) min", value: $services.chase.remoteFeeds.pollSeconds, in: 60...1800, step: 60)
            } footer: {
                Text("The helper on your PC publishes local reports and other feeds here. Its setup guide gives you the address, and its page on the PC shows the app key. The key stays on this device. Leave both empty if you don't run it.")
            }
            Section {
                Button {
                    checking = true
                    Task {
                        await LocalStore.shared.refresh(services: services, model: AppModel.shared, force: true)
                        checking = false
                    }
                } label: {
                    HStack {
                        Text("Check the connection")
                        if checking { ProgressView() }
                    }
                }
                .disabled(checking || !engine.isSetUp)
                TimelineView(.periodic(from: .now, by: 10)) { t in Text(engine.line(now: t.date)) }
                if let p = engine.problem { Text(p).font(.caption).foregroundStyle(.orange) }
            }
            Section {
                Toggle("Tell the PC roughly where I am during a chase", isOn: $services.chase.remoteFeeds.sharePosition)
                if let d = engine.positionSent { LabeledContent("Last sent", value: d.formatted(date: .omitted, time: .shortened)) }
            } footer: {
                Text("While a chase is open, every 5 minutes, rounded to about half a mile. It lets the PC watch the sources around you and ahead of you. Only your own PC gets it.")
            }
            Section {
                SecureField("Backup topic", text: $topic)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: topic) { _, v in KeychainStore.set(v.trimmingCharacters(in: .whitespacesAndNewlines), for: EngineKeys.backupTopic) }
                TextField("ntfy server", text: $services.chase.remoteFeeds.ntfyServer)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Backup")
            } footer: {
                Text("Used only when the PC can't be reached directly. The PC's page shows the topic name. Anyone who knows it can read it, so keep it to yourself.")
            }
        }
        .navigationTitle("Background engine")
    }
}

/// What's plugged in, for checking a build.
struct ModulesView: View {
    @EnvironmentObject var services: ChaseServices

    var body: some View {
        List {
            if !services.registry.problems.isEmpty {
                Section("Problems") {
                    ForEach(services.registry.problems.map { $0.description }, id: \.self) { Text($0).foregroundStyle(.red) }
                }
            }
            ForEach(services.registry.modules) { m in
                Section(m.name) {
                    ForEach(m.sections) { s in
                        LabeledContent(s.title, value: "\(s.tab.title)\(s.isPlaceholder ? " · placeholder" : "")")
                    }
                    ForEach(m.mapLayers) { l in LabeledContent(l.title, value: "Map · \(l.group.title)") }
                    ForEach(m.jobs) { j in LabeledContent(j.title, value: "Every \(max(1, j.everySeconds / 60)) min") }
                }
            }
        }
        .navigationTitle("Modules")
    }
}
