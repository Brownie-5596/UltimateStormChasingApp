import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore

/// The one card style for anything tapped on the map.
struct MapCardView: View {
    let card: MapDetailCard
    /// Off in the tap list, where the row above already shows the title.
    var showHeader = true
    var onAction: (MapDetailCard.Action) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showHeader { MapCardHeader(card: card) }
            if !card.pictures.isEmpty { MapCardPictures(pictures: card.pictures).id(card.id) }
            if !card.rows.isEmpty {
                // Label and value side by side, not at opposite edges of the screen.
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 2) {
                    ForEach(card.rows, id: \.self) { row in
                        GridRow {
                            Text(row.label).foregroundStyle(.secondary)
                            Text(row.value)
                        }
                    }
                }
                .font(.subheadline)
            }
            if let text = card.text, !text.isEmpty {
                Text(text).font(.callout).lineLimit(8)
            }
            if !card.actions.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(card.actions.enumerated()), id: \.element.id) { i, action in
                            if i == 0 {
                                // The main button (Open, Details…) stands out.
                                Button { onAction(action) } label: {
                                    Label(action.title, systemImage: action.systemImage)
                                        .font(.headline)
                                        .frame(minHeight: 36)
                                }
                                .buttonStyle(.borderedProminent)
                            } else {
                                Button { onAction(action) } label: {
                                    Label(action.title, systemImage: action.systemImage)
                                        .frame(minHeight: 36)
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}

/// Icon, title and place of a card.
struct MapCardHeader: View {
    let card: MapDetailCard

    var body: some View {
        HStack(spacing: 10) {
            IconImage(card.systemImage)
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color(mapHex: card.color), in: Circle())
            VStack(alignment: .leading, spacing: 0) {
                Text(card.title).font(.subheadline.weight(.semibold))
                if let sub = card.subtitle, !sub.isEmpty {
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }
}

/// One thing under the finger in the tap list: a single row that opens in place.
struct MapTapRow: View {
    let card: MapDetailCard
    var onAction: (MapDetailCard.Action) -> Void
    @State private var open: Bool

    init(card: MapDetailCard, startsOpen: Bool, onAction: @escaping (MapDetailCard.Action) -> Void) {
        self.card = card
        self.onAction = onAction
        _open = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } label: {
                HStack {
                    MapCardHeader(card: card)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Closes the details" : "Opens the details")
            if open { MapCardView(card: card, showHeader: false, onAction: onAction).padding(.leading, 40) }
        }
        .listRowInsets(MapTapSheet.rowInsets)
    }
}

/// What a tap found: alerts there (like the old map), every layer's card, and the scanners for that county.
struct MapTapSheet: View {
    let result: MapTapResult
    @EnvironmentObject var model: AppModel
    @Environment(\.openURL) private var openURL
    @State private var route: MapRoute?

    static let rowInsets = EdgeInsets(top: 2, leading: 12, bottom: 2, trailing: 12)

    private var reports: [MapDetailCard] { result.cards.filter(MapTapOrder.isReport) }
    /// Cameras and plows: you tapped them for the picture, so they come first, also inside a warning.
    private var pictures: [MapDetailCard] { result.cards.filter { !$0.pictures.isEmpty } }
    private var others: [MapDetailCard] { result.cards.filter { !MapTapOrder.isReport($0) && $0.pictures.isEmpty } }

    var body: some View {
        NavigationStack {
            List {
                if !pictures.isEmpty {
                    Section("Pictures") {
                        ForEach(pictures) { card in
                            MapTapRow(card: card, startsOpen: card.id == pictures.first?.id) { handle($0, card: card) }
                        }
                    }
                }
                if !reports.isEmpty {
                    Section("Reports") {
                        ForEach(reports) { card in
                            MapTapRow(card: card, startsOpen: reports.count <= 2) { handle($0, card: card) }
                        }
                    }
                }
                if result.hasAlerts {
                    Section("Alerts here") {
                        ForEach(result.alerts) { info in
                            NavigationLink { AlertDetailView(info: info) } label: { AlertRow(info: info) }
                                .listRowInsets(Self.rowInsets)
                        }
                        ForEach(result.mapAlerts) { a in
                            NavigationLink { MapAlertDetailView(alert: a) } label: { MapAlertRow(alert: a) }
                                .listRowInsets(Self.rowInsets)
                        }
                    }
                }
                if !others.isEmpty {
                    Section(reports.isEmpty && !result.hasAlerts ? "What's here" : "Also here") {
                        ForEach(others) { card in
                            MapTapRow(card: card, startsOpen: reports.isEmpty && pictures.isEmpty && card.id == others.first?.id) { handle($0, card: card) }
                        }
                    }
                }
                if let c = result.county {
                    Section {
                        CountyScannerRow(county: c, detail: "Scanners here")
                        let others = result.alerts.flatMap { CountyDirectory.counties(for: $0.alert) }
                            .reduce(into: [County]()) { out, x in if x != c && !out.contains(x) { out.append(x) } }
                        ForEach(others.prefix(6)) { x in CountyScannerRow(county: x, detail: "In this alert") }
                    } header: {
                        Text("Scanners")
                    } footer: {
                        Text("Turn this off in the layer menu.")
                    }
                }
            }
            .listSectionSpacing(.compact)
            .environment(\.defaultMinListRowHeight, 36)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $route) { r in MapRouteView(route: r.route) }
        }
    }

    private var title: String {
        if !result.hasAlerts, result.cards.count == 1 { return result.cards[0].title }
        if !result.hasAlerts, result.cards.isEmpty { return result.county?.displayName ?? "Here" }
        return "Here"
    }

    private func handle(_ action: MapDetailCard.Action, card: MapDetailCard) {
        MapActions.perform(action, card: card, openURL: openURL) { route = MapRoute($0) }
    }
}

/// Carries out a card button.
@MainActor
enum MapActions {
    static func perform(_ action: MapDetailCard.Action, card: MapDetailCard, openURL: OpenURLAction, route: (String) -> Void) {
        switch action.kind {
        case .openURL(let url):
            openURL(url)
        case .speak(let text):
            AppModel.shared.say(Announcement(date: Date(), category: .summary, title: card.title, spokenText: text, notify: false))
        case .directions(let p):
            if let url = URL(string: "http://maps.apple.com/?daddr=\(p.lat),\(p.lon)&dirflg=d") { openURL(url) }
        case .route(let r):
            route(r)
        }
    }
}

/// The screen a card's route button opens.
struct MapRouteView: View {
    let route: String
    @EnvironmentObject var model: AppModel

    var body: some View {
        let parts = route.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? ""
        let id = parts.count > 1 ? parts[1] : ""
        switch kind {
        case "alert":
            if let info = model.activeAlerts.first(where: { $0.id == id }) {
                AlertDetailView(info: info)
            } else {
                ContentUnavailableView("This alert has ended", systemImage: "checkmark.circle")
            }
        case "chaser":
            ChaserDetailView(chaserID: id)
        case "scanners":
            if let c = CountyDirectory.county(fips: id) {
                List { CountyScannerRow(county: c, detail: "Scanners here") }
                    .navigationTitle(c.displayName)
            } else {
                ContentUnavailableView("No scanners found", systemImage: "antenna.radiowaves.left.and.right.slash")
            }
        default:
            if let view = MapLayerCenter.shared.routeView(route) {
                view
            } else {
                ContentUnavailableView("Not available", systemImage: "questionmark.circle")
            }
        }
    }
}

/// A single card floating over the map, only as tall as its text: X to close (or tap empty map), the main button
/// first. Scanners for the tapped county are one tap away.
struct MapFloatingCard: View {
    let result: MapTapResult
    var onAction: (MapDetailCard.Action, MapDetailCard) -> Void
    var onScanners: () -> Void
    var onClose: () -> Void

    var body: some View {
        if let card = result.cards.first {
            VStack(alignment: .leading, spacing: 8) {
                MapCardView(card: card) { onAction($0, card) }
                    .padding(.trailing, 36)
                if let c = result.county {
                    Button(action: onScanners) {
                        Label("Scanners in \(c.displayName)", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(14)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 520, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .topTrailing) {
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 48, height: 48)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
    }
}
