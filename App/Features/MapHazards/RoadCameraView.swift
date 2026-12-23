import SwiftUI
import UIKit
import StormRadioCore
import HazardsCore

/// The latest pictures of one 511 camera, each with when it was taken.
struct RoadCameraView: View {
    let camera: RoadCamera

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                ForEach(camera.views) { RoadCameraPicture(view: $0) }
                Text("From \(camera.state.name) 511. Pictures download only while this page is open.").font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .navigationTitle(camera.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct RoadCameraPicture: View {
    let view: RoadCamera.View
    @State private var image: UIImage?
    @State private var taken: Date?
    @State private var problem: String?
    @State private var loading = false

    private static let http = HazardFetcher(timeout: 20)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(view.title).font(.headline)
                Spacer()
                Button { Task { await load() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }.disabled(loading)
            }
            if let image {
                Image(uiImage: image).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                TimelineView(.periodic(from: .now, by: 30)) { ctx in age(now: ctx.date) }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        .task { await load() }
    }

    @ViewBuilder private func age(now: Date) -> some View {
        if let taken {
            let seconds = now.timeIntervalSince(taken)
            let old = seconds > 1800
            Label("\(old ? "OLD picture: " : "")\(taken.formatted(date: .abbreviated, time: .shortened)) (\(HazardWords.ago(seconds)))", systemImage: old ? "exclamationmark.triangle.fill" : "clock")
                .foregroundStyle(old ? Color.orange : .secondary)
        } else {
            Label("The state doesn't say when this was taken. It may be old.", systemImage: "questionmark.circle").foregroundStyle(.orange)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let r = try await Self.http.fetch(view.url)
            guard let i = UIImage(data: r.data) else { problem = "The camera didn't send a picture."; return }
            image = i
            taken = r.modified
            problem = nil
        } catch {
            if Task.isCancelled { return }
            problem = "Couldn't get the picture: \(error.localizedDescription)" + (image == nil ? "" : " The one above is the last one.")
        }
    }
}
