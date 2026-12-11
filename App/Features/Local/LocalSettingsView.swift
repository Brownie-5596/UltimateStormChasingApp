import SwiftUI
import StormRadioCore
import ChaseKit
import LocalCore

/// Settings › Chase modules › Local reports & who to call (also opened from Feed › Local).
struct LocalSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @ObservedObject private var store = LocalStore.shared
    @State private var mpingKey = KeychainStore.get(LocalKeys.mping) ?? ""
    @State private var confirmClearHistory = false

    private var s: Binding<LocalSettings> { services.binding(LocalSettings.self) }

    var body: some View {
        Form {
            Section {
                Picker("Show reports from", selection: s.scope) {
                    ForEach(LocalCountyScope.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                if s.wrappedValue.scope == .withinMiles {
                    Stepper(value: s.radiusMiles, in: 10...400, step: 10) { Text("Within \(Int(s.wrappedValue.radiusMiles)) mi") }
                }
                Stepper(value: s.maxAgeHours, in: 0...24, step: 1) {
                    Text(s.wrappedValue.maxAgeHours == 0 ? "Keep reports for a day" : "Hide reports older than \(Int(s.wrappedValue.maxAgeHours)) hr")
                }
                Toggle("Hide reports with no known place", isOn: s.hideUnplaced)
                Toggle("Newest first (instead of most urgent first)", isOn: s.newestFirst)
            } header: {
                Text("Where")
            } footer: {
                Text("\"Near you\" is your county and the ones around it. \"Under warnings near you\" uses the warnings the radio is tracking.")
            }

            Section {
                NavigationLink { KeywordListEditor(title: "Urgent words", values: s.keywords.critical) } label: {
                    LabeledContent("Urgent", value: "\(s.wrappedValue.keywords.critical.count) words")
                }
                NavigationLink { KeywordListEditor(title: "Notable words", values: s.keywords.notable) } label: {
                    LabeledContent("Notable", value: "\(s.wrappedValue.keywords.notable.count) words")
                }
                NavigationLink { KeywordListEditor(title: "Low-priority words", values: s.keywords.low) } label: {
                    LabeledContent("Low (tests, drills)", value: "\(s.wrappedValue.keywords.low.count) words")
                }
                Button("Restore the standard word lists") { s.wrappedValue.keywords = .defaults }
            } header: {
                Text("Urgency ranking")
            } footer: {
                Text("A phrase matches when its words appear close together in any order, so \"power lines down\" also matches \"downed power lines\". NWS tornado reports are always urgent; hail, wind damage and floods are notable.")
            }

            Section("Muted") {
                NavigationLink { KeywordListEditor(title: "Muted sources", values: s.mutes.sources) } label: {
                    LabeledContent("Sources", value: "\(s.wrappedValue.mutes.sources.count)")
                }
                NavigationLink { KeywordListEditor(title: "Muted words", values: s.mutes.keywords) } label: {
                    LabeledContent("Words", value: "\(s.wrappedValue.mutes.keywords.count)")
                }
                NavigationLink { MutedCountiesEditor(fips: s.mutes.counties) } label: {
                    LabeledContent("Counties", value: "\(s.wrappedValue.mutes.counties.count)")
                }
                if !s.wrappedValue.mutes.reportIDs.isEmpty {
                    Button("Show \(s.wrappedValue.mutes.reportIDs.count) hidden items again") { s.wrappedValue.mutes.reportIDs = [] }
                }
            }

            sourcesSection

            Section {
                Toggle("Read urgent items aloud", isOn: s.speech.enabled)
                if s.wrappedValue.speech.enabled {
                    Picker("Read items that are at least", selection: s.speech.minUrgency) {
                        Text("Urgent").tag(LocalUrgency.critical)
                        Text("Notable").tag(LocalUrgency.notable)
                    }
                    Stepper(value: s.speech.maxMiles, in: 0...200, step: 5) {
                        Text(s.wrappedValue.speech.maxMiles == 0 ? "At any distance" : "Within \(Int(s.wrappedValue.speech.maxMiles)) mi")
                    }
                    TonePicker(title: "Sound", tone: Binding(get: { ToneID(rawValue: s.wrappedValue.speech.tone) },
                                                            set: { s.wrappedValue.speech.tone = $0.rawValue }))
                    Stepper(value: s.speech.priority, in: 1...7) { Text("Priority \(s.wrappedValue.speech.priority)") }
                }
            } header: {
                Text("Speech")
            } footer: {
                Text("Local reports are read through the radio with their own sound, at a priority below warnings (7 at most), and never cut anything off. Nothing is read while the radio is snoozed.")
            }

            Section {
                Stepper(value: s.merge.maxKilometers, in: 1...30, step: 1) { Text("Same place: within \(Int(s.wrappedValue.merge.maxKilometers)) km or same county") }
                Stepper(value: s.merge.maxMinutes, in: 5...120, step: 5) { Text("Same time: within \(Int(s.wrappedValue.merge.maxMinutes)) min") }
                Stepper(value: s.merge.minSimilarity, in: 0.2...0.9, step: 0.05) {
                    Text("Similar words: \(Int((s.wrappedValue.merge.minSimilarity * 100).rounded()))% shared")
                }
            } header: {
                Text("Merging duplicates")
            }

            Section {
                NavigationLink { WhoToCallSettingsView() } label: { Label("Spotter lines and your numbers", systemImage: "phone") }
            } header: {
                Text("Who to call")
            }

            Section {
                TextField("Your name (for the phone script)", text: s.reporter.name)
                TextField("Role (e.g. trained storm spotter)", text: s.reporter.role)
                TextField("Spotter ID", text: s.reporter.spotterID).autocorrectionDisabled()
                StringListField(title: "Hashtags for X posts", placeholder: "#ndwx, #newx", values: s.reporter.hashtags)
                TextField("Add to the end of X posts", text: s.reporter.postSuffix)
                SecureField("mPING API key (optional)", text: $mpingKey)
                    .onSubmit { KeychainStore.set(mpingKey, for: LocalKeys.mping) }
                    .onDisappear { KeychainStore.set(mpingKey, for: LocalKeys.mping) }
            } header: {
                Text("Report formatter")
            } footer: {
                Text("Sending to mPING needs an mPING \"App\" key (request one from the mPING team). Without it, the formatter opens mPING for you. The key stays in the iPad's Keychain, never in the settings file.")
            }

            Section {
                LabeledContent("Saved", value: "\(store.history.days().count) days, \(OfflineStore.sizeText(Int64(store.history.sizeBytes())))")
                Stepper(value: s.keepHistoryDays, in: 0...365, step: 7) {
                    Text(s.wrappedValue.keepHistoryDays == 0 ? "Keep forever" : "Keep \(s.wrappedValue.keepHistoryDays) days")
                }
                Button("Delete all history", role: .destructive) { confirmClearHistory = true }
            } header: {
                Text("History (for replay)")
            }
        }
        .navigationTitle("Local reports")
        .confirmationDialog("Delete every saved local report?", isPresented: $confirmClearHistory, titleVisibility: .visible) {
            Button("Delete history", role: .destructive) {
                for d in store.history.days() {
                    try? FileManager.default.removeItem(at: store.history.directory.appendingPathComponent("\(d).jsonl"))
                }
            }
        }
    }

    private var sourcesSection: some View {
        Section {
            Toggle("Background engine feed", isOn: s.sources.engine)
            if s.wrappedValue.sources.engine && services.chase.remoteFeeds.baseURL.isEmpty {
                Text("Set the engine's address in Settings › Chasing › Background engine.").font(.caption).foregroundStyle(.orange)
            }
            Toggle("NWS & spotter reports (from the radio)", isOn: s.sources.stormReports)
            Toggle("NWS statements & storm reports (IEMBot)", isOn: s.sources.iembot)
            NavigationLink { BlueskyAccountsEditor(accounts: s.sources.bluesky) } label: {
                LabeledContent("Bluesky accounts", value: "\(s.wrappedValue.sources.bluesky.count)")
            }
            NavigationLink { KeywordListEditor(title: "Bluesky searches", values: s.sources.blueskySearches,
                                               footer: "Each search shows the newest 25 posts from the last 6 hours (Bluesky needs a login for more).") } label: {
                LabeledContent("Bluesky searches", value: "\(s.wrappedValue.sources.blueskySearches.count)")
            }
            NavigationLink { RSSSourcesEditor(sources: s.sources.rss) } label: {
                LabeledContent("RSS feeds", value: "\(s.wrappedValue.sources.rss.count)")
            }
            Toggle("Show example items", isOn: s.sources.showSamples)
        } header: {
            Text("Sources")
        } footer: {
            Text("X and Facebook pages are read by the background engine on your PC. Example items are marked EXAMPLE and are never saved to history.")
        }
    }
}

/// Edits a list of words or phrases.
struct KeywordListEditor: View {
    let title: String
    @Binding var values: [String]
    var footer: String?
    @State private var newValue = ""

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Add", text: $newValue)
                        .textInputAutocapitalization(.never)
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newValue.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                if let footer { Text(footer) }
            }
            Section {
                ForEach(values, id: \.self) { Text($0) }
                    .onDelete { values.remove(atOffsets: $0) }
                if values.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(title)
        .toolbar { EditButton() }
    }

    private func add() {
        let v = newValue.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, !values.contains(where: { $0.caseInsensitiveCompare(v) == .orderedSame }) else { return }
        values.append(v)
        newValue = ""
    }
}

/// Muted counties, with a search to add one.
struct MutedCountiesEditor: View {
    @Binding var fips: [String]
    @State private var search = ""

    var body: some View {
        Form {
            Section("Add a county") {
                TextField("County name (e.g. Polk MN)", text: $search).autocorrectionDisabled()
                ForEach(search.isEmpty ? [] : CountyDirectory.search(search, limit: 8)) { c in
                    Button(c.displayName) {
                        if !fips.contains(c.fips) { fips.append(c.fips) }
                        search = ""
                    }
                }
            }
            Section("Muted") {
                ForEach(fips, id: \.self) { f in Text(CountyDirectory.county(fips: f)?.displayName ?? f) }
                    .onDelete { fips.remove(atOffsets: $0) }
                if fips.isEmpty { Text("None").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Muted counties")
    }
}

struct BlueskyAccountsEditor: View {
    @Binding var accounts: [BlueskyAccount]
    @State private var handle = ""
    @State private var name = ""
    @State private var states = ""

    var body: some View {
        Form {
            Section {
                TextField("Handle (e.g. someone.bsky.social)", text: $handle)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Name to show (optional)", text: $name)
                TextField("Only in states (e.g. NE, IA; empty = always)", text: $states)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Add account") {
                    let a = BlueskyAccount(handle: handle, name: name, states: Self.states(states))
                    guard !a.handle.isEmpty, !accounts.contains(where: { $0.handle == a.handle }) else { return }
                    accounts.append(a)
                    handle = ""
                    name = ""
                    states = ""
                }
                .disabled(handle.trimmingCharacters(in: .whitespaces).isEmpty)
            } footer: {
                Text("Public posts are read without a login.")
            }
            Section("Following") {
                ForEach(accounts) { a in
                    VStack(alignment: .leading) {
                        Text(a.displayName)
                        Text("@\(a.handle)\(a.states.isEmpty ? "" : " · \(a.states.joined(separator: ", "))")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { accounts.remove(atOffsets: $0) }
            }
        }
        .navigationTitle("Bluesky accounts")
    }

    static func states(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == " " }).map { $0.uppercased() }.filter { $0.count == 2 }
    }
}

struct RSSSourcesEditor: View {
    @Binding var sources: [RSSSource]
    @State private var name = ""
    @State private var url = ""
    @State private var states = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $name)
                TextField("Feed address (https://…)", text: $url)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Only in states (e.g. ND, MN; empty = always)", text: $states)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Add feed") {
                    sources.append(RSSSource(name: name.isEmpty ? url : name, url: url, states: BlueskyAccountsEditor.states(states)))
                    name = ""
                    url = ""
                    states = ""
                }
                .disabled(!(url.hasPrefix("https://") || url.hasPrefix("http://")))
            }
            Section("Feeds") {
                ForEach(sources) { r in
                    VStack(alignment: .leading) {
                        Text(r.name)
                        Text(r.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .onDelete { sources.remove(atOffsets: $0) }
            }
        }
        .navigationTitle("RSS feeds")
    }
}
