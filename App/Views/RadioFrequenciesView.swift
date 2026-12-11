import SwiftUI
import StormRadioCore

/// What you can listen to on a handheld (e.g. a Baofeng UV-5R) where you are: NOAA Weather Radio, repeaters, chaser and
/// calling channels, FRS/GMRS and MURS, plus your own channels.
struct RadioFrequenciesView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: RadioChannels.Channel?
    @State private var updating = false
    @State private var updateStatus: String?

    var body: some View {
        let county = model.yourCounty
        let ref = model.currentReferencePoint
        List {
            noaaSection(county: county, ref: ref)
            nearbySection(county: county, ref: ref)
            myChannelsSection
            hamSection(county: county, ref: ref)
            Section {
                ForEach(RadioChannels.simplex) { ch in ChannelRow(channel: ch) }
                DisclosureGroup("FRS / GMRS channels 1–22") {
                    ForEach(RadioChannels.frsGMRS) { ch in ChannelRow(channel: ch) }
                }
                DisclosureGroup("MURS channels") {
                    ForEach(RadioChannels.murs) { ch in ChannelRow(channel: ch) }
                }
                DisclosureGroup("NOAA weather channels WX1–WX7") {
                    ForEach(RadioChannels.noaa) { ch in ChannelRow(channel: ch) }
                }
            } header: {
                Text("Chaser, calling & radio-service channels")
            } footer: {
                Text("A UV-5R receives all of these (FM, 136–174 and 400–520 MHz). Listening is fine without a license. Transmitting on 2 m / 70 cm needs a ham license; FRS, GMRS and MURS need radios certified for those services (the UV-5R isn't), so treat those as listen-only. Research teams like DOW use different channels each project — add any you hear under My channels.")
            }
            Section {
                ModePicker(title: "When I drive into a new county", mode: $model.settings.general.radio.newCountyMode)
                IntStepper(title: "Repeater search radius", value: $model.settings.general.radio.repeaterMiles, range: 5...100, step: 5, unit: " mi")
                Button(updating ? "Updating…" : "Update the NOAA Weather Radio list") {
                    updating = true
                    Task {
                        updateStatus = await model.updateNWR()
                        updating = false
                    }
                }
                .disabled(updating)
                if let s = updateStatus { Text(s).font(.caption).foregroundStyle(.secondary) }
                Text(model.nwr.updated.map { "NOAA list from \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "NOAA list built into this version of the app")
                    .font(.caption2).foregroundStyle(.secondary)
            } header: {
                Text("Options")
            } footer: {
                Text("The county heads-up says the local NOAA Weather Radio frequency as you cross county lines (GPS mode). Updating downloads the NWS transmitter list (about 2.5 MB) with current outages.")
            }
        }
        .navigationTitle("Your radio")
        .sheet(item: $editing) { ch in
            ChannelEditor(channel: ch) { saved in
                if let i = model.settings.general.radio.myChannels.firstIndex(where: { $0.id == saved.id }) {
                    model.settings.general.radio.myChannels[i] = saved
                } else {
                    model.settings.general.radio.myChannels.append(saved)
                }
            }
        }
    }

    @ViewBuilder private func noaaSection(county: County?, ref: GeoPoint?) -> some View {
        Section {
            if let c = county {
                let stations = model.nwr.stations(forCounty: c.fips, near: ref)
                if stations.isEmpty { Text("No NOAA Weather Radio coverage listed for this county.").foregroundStyle(.secondary) }
                ForEach(Array(stations.enumerated()), id: \.offset) { i, s in
                    NWRRow(t: s.transmitter, part: s.part, ref: ref, best: i == 0)
                }
                LabeledContent("SAME code (for weather radios)", value: "0" + c.fips)
                    .font(.caption)
            } else {
                Text("Waiting for your location…").foregroundStyle(.secondary)
            }
        } header: {
            Text("NOAA Weather Radio · \(county?.displayName ?? "here")")
        } footer: {
            Text("Stations that broadcast warnings for this county, the one you'll most likely hear best first. They're on 162.400–162.550 MHz (WX1–WX7).")
        }
    }

    @ViewBuilder private func nearbySection(county: County?, ref: GeoPoint?) -> some View {
        if let p = ref {
            let covering = Set(county.map { model.nwr.stations(forCounty: $0.fips).map(\.transmitter.id) } ?? [])
            let others = model.nwr.nearby(p, miles: 70, limit: 10).filter { !covering.contains($0.transmitter.id) }
            if !others.isEmpty {
                Section("Other NOAA transmitters within 70 miles") {
                    ForEach(others, id: \.transmitter.id) { item in NWRRow(t: item.transmitter, part: "", ref: p, best: false) }
                }
            }
        }
    }

    private var myChannelsSection: some View {
        Section {
            ForEach(model.settings.general.radio.myChannels) { ch in
                Button { editing = ch } label: { ChannelRow(channel: ch) }
                    .buttonStyle(.plain)
            }
            .onDelete { model.settings.general.radio.myChannels.remove(atOffsets: $0) }
            .onMove { model.settings.general.radio.myChannels.move(fromOffsets: $0, toOffset: $1) }
            Button { editing = RadioChannels.Channel(name: "", frequency: "") } label: { Label("Add a channel", systemImage: "plus.circle.fill") }
        } header: {
            Text("My channels")
        } footer: {
            Text("Your chaser channel, a club or Skywarn repeater (with its tone), a research team's channel… They're saved with your settings.")
        }
    }

    @ViewBuilder private func hamSection(county: County?, ref: GeoPoint?) -> some View {
        Section {
            if let p = ref {
                Link(destination: RadioChannels.repeaterBookURL(near: p, miles: model.settings.general.radio.repeaterMiles)) {
                    Label("Ham repeaters within \(model.settings.general.radio.repeaterMiles) miles (RepeaterBook)", systemImage: "antenna.radiowaves.left.and.right")
                }
            }
            if let c = county {
                if case .county(let e) = model.scanner.directory.lookup(c) {
                    Link(destination: RadioChannels.radioReferenceCounty(ctid: e.ctid)) {
                        Label("\(c.displayName) frequencies (RadioReference)", systemImage: "list.bullet.rectangle")
                    }
                } else {
                    Link(destination: RadioChannels.radioReferenceState(stateFIPS: c.stateFIPS)) {
                        Label("\(c.state) frequencies by county (RadioReference)", systemImage: "list.bullet.rectangle")
                    }
                }
            }
        } header: {
            Text("Repeaters & local frequencies")
        } footer: {
            Text("Skywarn nets usually meet on a local 2 m or 70 cm repeater when storms are around; RepeaterBook lists each repeater's frequency, offset and tone. RadioReference lists the county's fire, police and EMS channels; look for \"FM\" or \"FMN\" (analog) ones your radio can hear.")
        }
    }
}

struct NWRRow: View {
    let t: NWRTransmitter
    let part: String
    let ref: GeoPoint?
    let best: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(t.frequency).font(.title3.monospacedDigit().bold())
                if let wx = t.weatherChannel { Text(wx).font(.caption2).foregroundStyle(.secondary) }
            }
            .frame(width: 86, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(t.site).font(.subheadline.weight(.semibold))
                    if best && !t.isOutOfService { Pill(text: "Best here", color: .green) }
                    if t.isOutOfService { Pill(text: "Out of service", color: .red) } else if t.isDegraded { Pill(text: "Degraded", color: .orange) }
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
                if let p = NWRCoverage.partText(part) { Text(p).font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    private var detail: String {
        var parts = [t.callSign]
        if let w = t.watts { parts.append("\(w) W") }
        if let r = ref {
            let d = Geo.distanceMiles(r, t.point)
            parts.append("\(Int(d.rounded())) mi \(Compass.abbreviation(for: Geo.bearing(from: r, to: t.point)))")
        }
        parts.append("NWS \(t.office)")
        return parts.joined(separator: " · ")
    }
}

struct ChannelRow: View {
    let channel: RadioChannels.Channel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(channel.frequency.isEmpty ? "—" : channel.frequency)
                .font(.body.monospacedDigit().bold())
                .frame(width: 86, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name.isEmpty ? "Channel" : channel.name).font(.subheadline)
                let extra = [channel.tone.isEmpty ? nil : "Tone \(channel.tone)", channel.note.isEmpty ? nil : channel.note].compactMap { $0 }
                if !extra.isEmpty { Text(extra.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }
}

struct ChannelEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var channel: RadioChannels.Channel
    var onSave: (RadioChannels.Channel) -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name (e.g. Chaser channel, OKC Skywarn)", text: $channel.name)
                TextField("Frequency in MHz (e.g. 146.550)", text: $channel.frequency).keyboardType(.decimalPad)
                TextField("Tone (e.g. 141.3), offset", text: $channel.tone)
                TextField("Note", text: $channel.note)
            }
            .navigationTitle("Channel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(channel); dismiss() }
                        .disabled(channel.frequency.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
