import SwiftUI
import MapKit
import StormRadioCore

/// Navigation value for one office product.
struct OfficeProductRoute: Hashable {
    let id: String
}

extension OfficeProductKind {
    var icon: String {
        switch self {
        case .warnings: return "exclamationmark.triangle.fill"
        case .statements: return "arrow.triangle.2.circlepath"
        case .special: return "exclamationmark.bubble.fill"
        case .shortTerm: return "clock.fill"
        case .publicInfo: return "megaphone.fill"
        case .stormReports: return "person.wave.2.fill"
        case .outlook: return "eye.fill"
        case .discussion: return "text.book.closed.fill"
        case .watches: return "eye.trianglebadge.exclamationmark.fill"
        case .otherHazards: return "wind"
        }
    }

    var color: Color {
        switch self {
        case .warnings: return .red
        case .statements: return .orange
        case .special: return .yellow
        case .shortTerm: return .teal
        case .publicInfo: return .purple
        case .stormReports: return .blue
        case .outlook: return .green
        case .discussion: return .gray
        case .watches: return .pink
        case .otherHazards: return .cyan
        }
    }
}

/// Feed › NWS offices: everything the offices around you put out, newest first.
struct OfficeFeedList: View {
    @EnvironmentObject var model: AppModel
    var search: String

    private var items: [OfficeProduct] {
        let kinds = Set(model.settings.general.officeFeed.enabledKinds)
        return model.officeProducts.filter { p in
            guard let k = p.kind, kinds.contains(k) else { return false }
            guard !search.isEmpty else { return true }
            return (p.title ?? p.name).localizedCaseInsensitiveContains(search) || (p.summary ?? "").localizedCaseInsensitiveContains(search)
                || p.officeName.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            Section {
                if model.feedOffices.isEmpty {
                    Text(model.officeFeedLoading ? "Finding the NWS offices around you…" : "Pull down to load. Needs your location or a fixed point.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Offices: " + model.feedOffices.map { o in "\(o) \(NWSOffices.office(o)?.city ?? "")" }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let t = model.officeFeedUpdated {
                    Text("Updated \(t.ago)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .listRowSeparator(.hidden)
            if model.settings.general.officeFeed.graphics, search.isEmpty { WeatherStoryRow() }
            if items.isEmpty && !model.officeFeedLoading && !model.feedOffices.isEmpty {
                Text("Nothing from these offices in the last few days with your filters.").font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(items) { p in
                NavigationLink(value: OfficeProductRoute(id: p.id)) { OfficeProductRow(p: p) }
            }
        }
        .listStyle(.plain)
        .refreshable {
            await model.refreshOfficeFeed()
            await WeatherStoryCenter.shared.check(model: model)
        }
        .task {
            // Loads while you look at it (the monitor loop keeps it current); see Settings › Data & display.
            model.officeFeedVisible = true
            defer { model.officeFeedVisible = false }
            if model.officeProducts.isEmpty || (model.officeFeedUpdated.map { Date().timeIntervalSince($0) > 180 } ?? true) {
                await model.refreshOfficeFeed()
            }
            await WeatherStoryCenter.shared.checkIfDue(model: model, now: Date(), looking: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60_000_000_000)
                if !Task.isCancelled { await WeatherStoryCenter.shared.checkIfDue(model: model, now: Date(), looking: true) }
                // Not monitoring: nothing else refreshes it.
                if !model.monitoring, !Task.isCancelled,
                   model.officeFeedUpdated.map({ Date().timeIntervalSince($0) > Double(model.settings.general.officeFeed.pollSeconds) }) ?? true {
                    await model.refreshOfficeFeed()
                }
            }
        }
    }
}

struct OfficeProductRow: View {
    let p: OfficeProduct

    var body: some View {
        let kind = p.kind ?? .special
        let survey = p.damageSurvey != nil
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: survey ? "tornado" : kind.icon)
                .foregroundStyle(survey ? Color.orange : kind.color)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(p.title ?? p.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer()
                    Text(p.issued.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                }
                if let s = p.summary { Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                HStack(spacing: 6) {
                    Pill(text: "NWS \(p.officeName)", color: kind.color)
                    Text(p.code).font(.caption2).foregroundStyle(.secondary)
                    if survey { Pill(text: "Damage survey", color: .orange) }
                    Text(p.issued.ago).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct OfficeProductDetailView: View {
    @EnvironmentObject var model: AppModel
    let id: String

    private var product: OfficeProduct? { model.officeProducts.first { $0.id == id } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let p = product {
                    Text(p.title ?? p.name).font(.title3.bold())
                    Text("NWS \(p.officeName) · \(p.name) · \(p.issued.formatted(date: .abbreviated, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        Button { model.readOfficeProduct(p) } label: { Label("Read it", systemImage: "speaker.wave.2.fill") }
                            .buttonStyle(.borderedProminent)
                        if let link = p.webPage { Link(destination: link) { Label("NWS page", systemImage: "safari") }.buttonStyle(.bordered) }
                        if let t = p.text {
                            ShareLink(item: t) { Label("Share", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered)
                        }
                    }
                    if let s = p.summary, p.damageSurvey == nil {
                        Text(s).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let survey = p.damageSurvey { DamageSurveyView(survey: survey) }
                    if let t = p.text {
                        GroupBox("Full text (tap a word to read from there)") {
                            ReadableText(t, sourceID: "office-\(p.id)", title: "\(p.name) from \(p.officeName)", speech: model.speech)
                        }
                    } else {
                        ProgressView("Loading the text…").frame(maxWidth: .infinity)
                    }
                } else {
                    Text("This product is no longer in the feed.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationBarTitleDisplayMode(.inline)
        .task { if product?.text == nil { _ = await model.loadOfficeProduct(id) } }
    }
}

/// Tornado tracks (start → end) on a map, with each one's rating, winds and path.
struct DamageSurveyView: View {
    let survey: DamageSurvey

    static func color(_ rating: String?) -> Color {
        let r = (rating ?? "").uppercased().replacingOccurrences(of: "-", with: "")
        switch r {
        case "EF0": return .green
        case "EF1": return .yellow
        case "EF2": return .orange
        case "EF3": return .red
        case "EF4": return .purple
        case "EF5": return .pink
        default: return .gray
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(survey.title).font(.headline)
            let mapped = survey.events.filter { $0.startPoint != nil }
            if !mapped.isEmpty {
                Map(initialPosition: .automatic) {
                    ForEach(Array(mapped.enumerated()), id: \.offset) { _, e in
                        if let a = e.startPoint {
                            if let b = e.endPoint, b != a {
                                MapPolyline(coordinates: [a.coordinate, b.coordinate])
                                    .stroke(Self.color(e.rating), lineWidth: 5)
                            }
                            Annotation(e.displayName, coordinate: a.coordinate) {
                                Text(e.rating ?? "?")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Self.color(e.rating), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                }
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            ForEach(Array(survey.events.enumerated()), id: \.offset) { _, e in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(e.displayName).font(.subheadline.weight(.semibold))
                        Spacer()
                        if let r = e.rating { Pill(text: r, color: Self.color(r)) }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 2) {
                        if let w = e.peakWind { row("Peak wind", w) }
                        if let l = e.pathLength { row("Path length", l) }
                        if let w = e.pathWidth { row("Path width", w) }
                        if let f = e.fatalities { row("Fatalities / injuries", "\(f) / \(e.injuries ?? "–")") }
                        if let s = e.startLocation { row("Start", [e.startTime, s].compactMap { $0 }.joined(separator: " · ")) }
                        if let s = e.endLocation { row("End", [e.endTime, s].compactMap { $0 }.joined(separator: " · ")) }
                    }
                    .font(.caption)
                    if let s = e.summary { Text(s).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v)
        }
    }
}

/// Settings › NWS office feed.
struct OfficeFeedSettingsView: View {
    @EnvironmentObject var model: AppModel

    private func kindBinding(_ k: OfficeProductKind) -> Binding<Bool> {
        Binding(get: { model.settings.general.officeFeed.kinds.contains(k.rawValue) }, set: { on in
            var list = model.settings.general.officeFeed.kinds.filter { $0 != k.rawValue }
            if on { list.append(k.rawValue) }
            model.settings.general.officeFeed.kinds = list
        })
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading) {
                    Text("Offices covering counties within \(Int(model.settings.general.officeFeed.radiusMiles)) miles")
                    Slider(value: $model.settings.general.officeFeed.radiusMiles, in: 0...300, step: 25)
                }
                if !model.feedOffices.isEmpty {
                    Text("Right now: " + model.feedOffices.map { "\($0) (\(NWSOffices.office($0)?.city ?? ""))" }.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
                StringListField(title: "Always include", placeholder: "ICT, AMA, FWD", values: $model.settings.general.officeFeed.extraOffices)
                StringListField(title: "Never include", placeholder: "office codes", values: $model.settings.general.officeFeed.hiddenOffices)
            } header: {
                Text("Offices")
            } footer: {
                Text("Your own office is always first. Office codes are the 3-letter NWS ids (Norman = OUN, Tulsa = TSA, Wichita = ICT, Fort Worth = FWD).")
            }
            Section {
                Toggle(isOn: $model.settings.general.officeFeed.graphics) { Label("Show the offices' graphics", systemImage: "photo.on.rectangle") }
                Toggle(isOn: $model.settings.general.officeFeed.graphicsNotify) { Label("Notify me about new graphics", systemImage: "bell") }
                    .disabled(!model.settings.general.officeFeed.graphics)
            } header: {
                Text("Graphics")
            } footer: {
                Text("Snowfall maps, timing and travel impacts from the offices above. New ones are looked for every 5 minutes while monitoring (15 on Data Saver). Each picture is about 1 MB, so on Data Saver it loads when you tap it.")
            }
            Section {
                ForEach(OfficeProductKind.allCases, id: \.self) { k in
                    Toggle(isOn: kindBinding(k)) { Label(k.label, systemImage: k.icon) }
                }
            } header: {
                Text("Show")
            } footer: {
                Text("\"Warnings (automated)\" are the warning products themselves (tornado, severe thunderstorm, flash flood…). Public info includes damage surveys, storm summaries and spotter talks.")
            }
            Section {
                IntStepper(title: "Check every", value: $model.settings.general.officeFeed.pollSeconds, range: 60...900, step: 30, unit: " s")
            } footer: {
                Text("While monitoring. New damage surveys can be announced: Settings › this profile › Forecast discussions & outlook.")
            }
        }
        .navigationTitle("NWS office feed")
    }
}
