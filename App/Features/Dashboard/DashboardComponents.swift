import SwiftUI
import UIKit
import SafariServices
import ChaseKit
import StormRadioCore
import DashboardCore

/// A rounded card with a title row.
struct DashCard<Content: View>: View {
    let title: String
    let systemImage: String
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: systemImage).font(.headline)
                Spacer()
                if let trailing { trailing }
            }
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color(.secondarySystemBackground)))
    }
}

/// "5 min old" that keeps itself current, orange once it's older than `staleAfter`.
struct AgeText: View {
    let date: Date?
    var staleAfter: TimeInterval = 30 * 60

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            if let date {
                Text(OfflineStore.ageText(since: date, now: ctx.date))
                    .foregroundStyle(ctx.date.timeIntervalSince(date) > staleAfter ? Color.orange : Color.secondary)
            } else {
                Text("Not loaded yet").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}

/// A big full-width button (44 pt+).
struct DashButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }
}

/// Stacked picture layers (bottom first) with an optional "you are here" dot, pinch to zoom, double-tap to reset.
struct LayeredImageView: View {
    @ObservedObject var store = DashboardStore.shared
    let layers: [PanelImage]
    /// Where you are, as fractions of the picture (0,0 top-left), for RealEarth / WSSI pictures.
    var marker: (x: Double, y: Double)? = nil
    var zoomable = false
    var aspect: CGFloat = 4.0 / 3.0

    @State private var scale: CGFloat = 1
    @State private var base: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private var held: Bool { layers.contains { store.heldByDataSaver($0) } }
    private var loading: Bool { layers.contains { store.loading.contains($0.id) } }
    private var error: String? { layers.compactMap { store.errors[$0.id] }.first }
    /// A layer that carries the weather isn't there, so the picture alone would look like "nothing going on".
    private var missingData: Bool { layers.contains { $0.isData && store.images[$0.id] == nil } }
    private var loaded: [UIImage] { layers.compactMap { store.images[$0.id]?.value } }

    var body: some View {
        ZStack {
            Rectangle().fill(Color.black.opacity(0.85))
            if !loaded.isEmpty {
                GeometryReader { geo in
                    ZStack {
                        ForEach(Array(layers.enumerated()), id: \.offset) { _, layer in
                            if let img = store.images[layer.id]?.value {
                                Image(uiImage: img).resizable().scaledToFit().opacity(layer.opacity)
                            }
                        }
                        if let m = marker {
                            YouAreHere().position(x: geo.size.width * m.x, y: geo.size.height * m.y)
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                }
            }
            VStack {
                Spacer()
                HStack {
                    if loading { ProgressView().tint(.white) }
                    if missingData, !loaded.isEmpty, !loading {
                        Label("Weather layer not loaded" + (error.map { ": \($0)" } ?? "") + ". This is only the background map.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold)).foregroundStyle(.black)
                            .padding(6).background(RoundedRectangle(cornerRadius: 6).fill(Color.orange))
                    } else if let error, loaded.isEmpty {
                        Label(error, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.white)
                    }
                    Spacer()
                    if held {
                        Button {
                            Task { for l in layers { await store.loadImage(l, force: true) } }
                        } label: {
                            Label("Data Saver: tap to load", systemImage: "arrow.down.circle").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(8)
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .gesture(zoomGesture, including: zoomable ? .all : .subviews)
        .onTapGesture(count: 2) {
            guard zoomable else { return }
            withAnimation { scale = 1; base = 1; offset = .zero; lastOffset = .zero }
        }
    }

    private var zoomGesture: some Gesture {
        SimultaneousGesture(
            MagnifyGesture()
                .onChanged { v in scale = min(6, max(1, base * v.magnification)) }
                .onEnded { _ in base = scale },
            DragGesture()
                .onChanged { v in
                    guard scale > 1 else { return }
                    offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                }
                .onEnded { _ in lastOffset = offset })
    }
}

struct YouAreHere: View {
    var body: some View {
        ZStack {
            Circle().fill(Color.white).frame(width: 16, height: 16)
            Circle().fill(Color.blue).frame(width: 11, height: 11)
        }
        .shadow(radius: 2)
        .accessibilityLabel("You are here")
    }
}

/// An arrow pointing along a compass bearing (0 = up/north).
struct BearingArrow: View {
    let degrees: Double
    var size: CGFloat = 22

    var body: some View {
        Image(systemName: "location.north.fill")
            .font(.system(size: size))
            .rotationEffect(.degrees(degrees))
            .accessibilityLabel("Toward \(Compass.name(for: degrees, style: .sixteen))")
    }
}

/// A web page inside the app (Safari view): WoFS, model sites, aurora tools.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let c = SFSafariViewController(url: url)
        c.dismissButtonStyle = .done
        return c
    }

    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
}

/// Identifiable wrapper so a URL can drive `.sheet(item:)`.
struct WebLink: Identifiable, Hashable {
    let url: URL
    var id: String { url.absoluteString }
}

/// A row that opens a link in the in-app browser.
struct LinkRow: View {
    let title: String
    let url: URL
    var systemImage = "safari"
    @Binding var open: WebLink?

    var body: some View {
        Button {
            open = WebLink(url: url)
        } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Small number + label pair used in the panels.
struct StatBox: View {
    let label: String
    let value: String
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(tint).lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum DashFormat {
    static func clock(_ d: Date?, tz: TimeZone = .current) -> String {
        guard let d else { return "–" }
        let f = DateFormatter()
        f.timeZone = tz
        f.dateFormat = "h:mm a"
        return f.string(from: d)
    }

    static func dayClock(_ d: Date?, tz: TimeZone = .current) -> String {
        guard let d else { return "–" }
        let f = DateFormatter()
        f.timeZone = tz
        f.dateFormat = "EEE h:mm a"
        return f.string(from: d)
    }

    static func int(_ v: Double?, suffix: String = "") -> String {
        v.map { "\(Int($0.rounded()))\(suffix)" } ?? "–"
    }

    static func degrees(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°" } ?? "–" }

    static func wind(_ w: WindVector?) -> String {
        guard let w else { return "–" }
        return "\(Compass.abbreviation(for: w.fromDirection)) \(Int(w.speed.rounded())) kt"
    }

    /// Storm motion as "toward NE at 35 mph".
    static func motion(_ w: WindVector?) -> String {
        guard let w else { return "–" }
        return "\(Compass.abbreviation(for: w.towardDirection)) \(Int((w.speed * Geo.mphPerKnot).rounded())) mph"
    }

    static func feet(_ meters: Double?) -> String {
        meters.map { "\(Int(($0 * 3.28084 / 10).rounded()) * 10) ft" } ?? "–"
    }
}
