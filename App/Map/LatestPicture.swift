import SwiftUI
import UIKit
import MapCore
import HazardsCore

/// A web picture with its age, so an old one never looks current. Downloads when shown.
struct LatestPicture: View {
    let title: String
    let url: URL
    var taken: Date?
    /// A set height (a map card), else as tall as the picture needs.
    var height: CGFloat?
    @State private var image: UIImage?
    @State private var modified: Date?
    @State private var problem: String?
    @State private var loading = false

    private static let http = HazardFetcher(timeout: 20)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.headline).lineLimit(2)
                Spacer()
                Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.buttonStyle(.borderless).disabled(loading)
            }
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(maxWidth: .infinity).frame(height: height)
                TimelineView(.periodic(from: .now, by: 30)) { ctx in age(now: ctx.date) }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity).frame(height: height ?? 160)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        .task(id: url) {
            image = nil
            await load()
        }
    }

    @ViewBuilder private func age(now: Date) -> some View {
        if let at = taken ?? modified {
            let seconds = now.timeIntervalSince(at)
            let old = seconds > 1800
            Label("\(old ? "OLD picture: " : "")\(at.formatted(date: .abbreviated, time: .shortened)) (\(HazardWords.ago(seconds)))", systemImage: old ? "exclamationmark.triangle.fill" : "clock")
                .foregroundStyle(old ? Color.orange : .secondary)
        } else {
            Label("The state doesn't say when this was taken. It may be old.", systemImage: "questionmark.circle").foregroundStyle(.orange)
        }
    }

    private func load() async {
        let asked = url
        loading = true
        defer { loading = false }
        do {
            let r = try await Self.http.fetch(asked)
            guard asked == url, !Task.isCancelled else { return }
            guard let i = UIImage(data: r.data) else { problem = "The camera didn't send a picture."; return }
            image = i
            modified = r.modified
            problem = nil
        } catch {
            if Task.isCancelled { return }
            problem = "Couldn't get the picture: \(error.localizedDescription)" + (image == nil ? "" : " The one above is the last one.")
        }
    }
}

/// The pictures on a map card, one at a time so only the one you look at is downloaded.
struct MapCardPictures: View {
    let pictures: [MapDetailCard.Picture]
    @State private var index = 0
    @Environment(\.verticalSizeClass) private var vSize

    var body: some View {
        let i = min(index, pictures.count - 1)
        VStack(spacing: 6) {
            LatestPicture(title: pictures[i].title, url: pictures[i].url, taken: pictures[i].taken, height: vSize == .compact ? 150 : 255)
            if pictures.count > 1 {
                HStack {
                    step("chevron.left", "Previous picture", i > 0) { index = i - 1 }
                    Spacer()
                    Text("\(i + 1) of \(pictures.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    Spacer()
                    step("chevron.right", "Next picture", i < pictures.count - 1) { index = i + 1 }
                }
            }
        }
    }

    private func step(_ icon: String, _ label: String, _ on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) { Image(systemName: icon).font(.title3.bold()).frame(width: 64, height: 44) }
            .buttonStyle(.bordered).disabled(!on).accessibilityLabel(label)
    }
}
