import SwiftUI
import UIKit
import StormRadioCore
import ChaseKit
import LocalCore

/// Who to call where you are: NWS (spotter line or main number), sheriff non-emergency, power company, road
/// conditions, highway patrol and the nearest ERs. One tap to call (on the iPad the call rings through the iPhone when
/// "Calls on Other Devices" is on).
struct WhoToCallView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    /// A county picked by hand (nil = where you are).
    @State private var pickedCounty: County?
    @State private var countySearch = ""
    @State private var editing: WhoToCallEntry?
    @State private var editText = ""

    private var settings: LocalSettings { services.chase.module(LocalSettings.self) }
    private var county: County? { pickedCounty ?? model.yourCounty }

    var body: some View {
        let card = WhoToCall.card(countyFIPS: county?.fips, at: pickedCounty == nil ? model.currentReferencePoint : pickedCounty?.point,
                                  overrides: settings.whoToCall)
        List {
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text(card.countyName.map { "\($0) County, \(card.state ?? "")" } ?? "Where are you?")
                            .font(.title2.bold())
                        Text(pickedCounty == nil ? "Where you are now" : "Picked by hand")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if pickedCounty != nil {
                        Button("Use my location") { pickedCounty = nil }.buttonStyle(.bordered)
                    }
                }
                TextField("Look up another county (e.g. Douglas NE)", text: $countySearch)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                if !countySearch.isEmpty {
                    ForEach(CountyDirectory.search(countySearch, limit: 6)) { c in
                        Button(c.displayName) {
                            pickedCounty = c
                            countySearch = ""
                        }
                    }
                }
                ForEach(card.notes, id: \.self) { n in
                    Label(n, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
                }
            }
            ForEach(WhoToCallKind.allCases, id: \.self) { kind in
                let list = card.entries(kind)
                if !list.isEmpty {
                    Section {
                        ForEach(list) { e in row(e, county: card.countyFIPS) }
                    } header: {
                        Label(kind.title, systemImage: kind.systemImage)
                    }
                }
            }
            Section {
                NavigationLink { WhoToCallSettingsView() } label: { Label("Edit numbers", systemImage: "pencil") }
            } footer: {
                Text("Numbers come from official lists (NWS office pages, the ND POST Board, the Nebraska PSC 911 list, EIA power company areas, CMS hospitals). Ones marked \"check\" aren't confirmed. Call 911 for emergencies.")
            }
        }
        .navigationTitle("Who to call")
        .alert(editTitle, isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Phone number", text: $editText).keyboardType(.phonePad)
            Button("Save") { saveEdit() }
            Button("Cancel", role: .cancel) { editing = nil }
        }
    }

    private var editTitle: String {
        switch editing?.kind {
        case .nwsOffice, .nwsSpotter: return "Spotter line for \(editing?.name ?? "")"
        case .sheriff: return "Non-emergency number"
        case .utility: return "Outage number for \(editing?.name ?? "")"
        default: return "Phone number"
        }
    }

    @ViewBuilder
    private func row(_ e: WhoToCallEntry, county: String?) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(e.name).font(.headline)
                    if !e.verified && e.phone != nil { Pill(text: "check", color: .orange) }
                    if e.kind == .utility, settings.whoToCall.starredUtility[county ?? ""] == e.name {
                        Image(systemName: "star.fill").foregroundStyle(.yellow)
                    }
                }
                if let p = e.phone { Text(p).font(.title3.monospacedDigit()) }
                if let d = e.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if let url = e.dialURL {
                Link(destination: url) {
                    Label("Call", systemImage: "phone.fill")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(Color.green, in: RoundedRectangle(cornerRadius: 12))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if let p = e.phone {
                Button { UIPasteboard.general.string = p } label: { Label("Copy number", systemImage: "doc.on.doc") }
                Button {
                    model.speech.speakNow(Announcement(date: Date(), category: .system, title: e.name,
                                                       spokenText: "\(e.name): \(WhoToCall.spokenNumber(p))", notify: false))
                } label: { Label("Read the number aloud", systemImage: "speaker.wave.2") }
            }
            if e.kind == .utility, let fips = county {
                Button {
                    var s = settings
                    s.whoToCall.starredUtility[fips] = s.whoToCall.starredUtility[fips] == e.name ? nil : e.name
                    services.chase.setModule(s)
                } label: { Label("Star as my power company here", systemImage: "star") }
            }
            if [WhoToCallKind.nwsOffice, .nwsSpotter, .sheriff, .utility].contains(e.kind) {
                Button {
                    editText = e.kind == .nwsOffice ? (settings.whoToCall.spotterLines[e.editKey ?? ""] ?? "") : (e.phone ?? "")
                    editing = e
                } label: {
                    Label(e.kind == .nwsOffice ? "Set the spotter line" : "Change the number", systemImage: "pencil")
                }
            }
        }
    }

    private func saveEdit() {
        guard let e = editing, let key = e.editKey else { return }
        var s = settings
        let v = editText.trimmingCharacters(in: .whitespaces)
        switch e.kind {
        case .nwsOffice, .nwsSpotter: s.whoToCall.spotterLines[key] = v.isEmpty ? nil : v
        case .sheriff: s.whoToCall.sheriffs[key] = v.isEmpty ? nil : v
        case .utility: s.whoToCall.utilityPhones[key] = v.isEmpty ? nil : v
        default: break
        }
        services.chase.setModule(s)
        editing = nil
    }
}

/// Settings › Local reports › Who to call: spotter lines and your own numbers.
struct WhoToCallSettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    @State private var newOffice = ""
    @State private var newOfficePhone = ""
    @State private var newName = ""
    @State private var newPhone = ""
    @State private var newArea = ""

    private var binding: Binding<LocalSettings> { services.binding(LocalSettings.self) }

    var body: some View {
        Form {
            Section {
                ForEach(binding.wrappedValue.whoToCall.spotterLines.keys.sorted(), id: \.self) { office in
                    LabeledContent("NWS \(NWSOffices.office(office)?.city ?? office)", value: binding.wrappedValue.whoToCall.spotterLines[office] ?? "")
                }
                .onDelete { idx in
                    let keys = binding.wrappedValue.whoToCall.spotterLines.keys.sorted()
                    for i in idx { binding.wrappedValue.whoToCall.spotterLines[keys[i]] = nil }
                }
                HStack {
                    TextField("Office (e.g. FGF)", text: $newOffice)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .frame(maxWidth: 140)
                    TextField("Spotter line", text: $newOfficePhone).keyboardType(.phonePad)
                    Button("Add") {
                        let o = NWSOffices.shortID(newOffice.trimmingCharacters(in: .whitespaces).uppercased())
                        guard !o.isEmpty, !newOfficePhone.isEmpty else { return }
                        binding.wrappedValue.whoToCall.spotterLines[o] = newOfficePhone
                        newOffice = ""
                        newOfficePhone = ""
                    }
                }
            } header: {
                Text("NWS spotter lines")
            } footer: {
                Text("Spotter lines aren't published online. Copy them from your spotter training cards (e.g. Grand Forks is FGF, Omaha is OAX).")
            }
            Section("Changed numbers") {
                let w = binding.wrappedValue.whoToCall
                ForEach(w.sheriffs.keys.sorted(), id: \.self) { fips in
                    LabeledContent(CountyDirectory.county(fips: fips)?.displayName ?? fips, value: w.sheriffs[fips] ?? "")
                }
                .onDelete { idx in
                    let keys = w.sheriffs.keys.sorted()
                    for i in idx { binding.wrappedValue.whoToCall.sheriffs[keys[i]] = nil }
                }
                ForEach(w.utilityPhones.keys.sorted(), id: \.self) { name in
                    LabeledContent(name, value: w.utilityPhones[name] ?? "")
                }
                .onDelete { idx in
                    let keys = w.utilityPhones.keys.sorted()
                    for i in idx { binding.wrappedValue.whoToCall.utilityPhones[keys[i]] = nil }
                }
                if w.sheriffs.isEmpty && w.utilityPhones.isEmpty {
                    Text("Long-press a number on the Who to call card to change it.").foregroundStyle(.secondary)
                }
            }
            Section {
                ForEach(binding.wrappedValue.whoToCall.custom) { c in
                    LabeledContent(c.name, value: c.phone + (c.area.isEmpty ? "" : " · \(areaName(c.area))"))
                }
                .onDelete { binding.wrappedValue.whoToCall.custom.remove(atOffsets: $0) }
                TextField("Name (e.g. Chase partner, tow truck)", text: $newName)
                TextField("Phone", text: $newPhone).keyboardType(.phonePad)
                TextField("Only in (state like ND, or county like Douglas NE; empty = everywhere)", text: $newArea)
                    .autocorrectionDisabled()
                Button("Add number") {
                    let area = resolveArea(newArea)
                    binding.wrappedValue.whoToCall.custom.append(WhoToCallCustom(name: newName, phone: newPhone, area: area))
                    newName = ""
                    newPhone = ""
                    newArea = ""
                }
                .disabled(newName.isEmpty || newPhone.isEmpty)
            } header: {
                Text("Your own numbers")
            }
        }
        .navigationTitle("Who to call numbers")
    }

    private func areaName(_ area: String) -> String {
        CountyDirectory.county(fips: area)?.displayName ?? area
    }

    private func resolveArea(_ text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        if t.count == 2 { return t.uppercased() }
        return CountyDirectory.search(t, limit: 1).first?.fips ?? t.uppercased()
    }
}
