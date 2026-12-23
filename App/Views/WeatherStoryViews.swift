import SwiftUI
import StormRadioCore

/// The offices' graphics side by side at the top of Feed › NWS offices.
struct WeatherStoryRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var center = WeatherStoryCenter.shared
    @State private var open: WeatherStory?

    var body: some View {
        Section {
            if center.stories.isEmpty {
                Text(center.loading ? "Looking for graphics…" : center.problem ?? "No graphics from these offices right now.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(center.stories) { s in
                            Button { open = s } label: { WeatherStoryCard(story: s, isNew: center.unopened.contains(s.id), wait: model.savingData) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 262)
            }
        } header: {
            Text("Graphics")
        } footer: {
            VStack(alignment: .leading) {
                if let t = center.checked { Text("Checked \(t.ago)") }
                if !center.stories.isEmpty, let p = center.problem { Text(p).foregroundStyle(.orange) }
            }
        }
        .navigationDestination(item: $open) { WeatherStoryView(story: $0) }
    }
}

private struct WeatherStoryCard: View {
    let story: WeatherStory
    let isNew: Bool
    /// On Data Saver the picture waits for your tap.
    let wait: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WeatherStoryPicture(story: story, wait: wait)
                .frame(width: 300, height: 169)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .topLeading) { if isNew { Pill(text: "New", color: .red).padding(8) } }
            Text(story.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text("NWS \(story.officeName) · \(story.updated.ago)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 300, alignment: .leading)
        .contentShape(Rectangle())
    }
}

struct WeatherStoryPicture: View {
    let story: WeatherStory
    var wait = false
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(story.pictureText) }
            else if failed { VStack(spacing: 8) { Label("Couldn't get the picture", systemImage: "exclamationmark.triangle"); Button("Try again") { Task { await load() } } } }
            else if wait { Label("Tap to load (about 1 MB)", systemImage: "photo") }
            else { ProgressView() }
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(story.id)\(wait)") {
            image = WeatherStoryCenter.shared.saved(story)
            if image == nil, !wait { await load() }
        }
    }

    private func load() async {
        failed = false
        do { image = try await WeatherStoryCenter.shared.picture(story) } catch { if !Task.isCancelled { failed = true } }
    }
}

/// One graphic, large. Pinch or double-tap to zoom.
struct WeatherStoryView: View {
    let story: WeatherStory
    @EnvironmentObject var model: AppModel
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GeometryReader { g in
                    let z = min(5, max(1, zoom * pinch))
                    ScrollView([.horizontal, .vertical], showsIndicators: false) {
                        WeatherStoryPicture(story: story).frame(width: g.size.width * z, height: g.size.height * z)
                    }
                    .scrollDisabled(z <= 1)
                    .gesture(MagnificationGesture().updating($pinch) { v, s, _ in s = v }.onEnded { zoom = min(5, max(1, zoom * $0)) })
                    .onTapGesture(count: 2) { withAnimation { zoom = zoom > 1 ? 1 : 2.5 } }
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                Text(story.title).font(.title3.bold())
                Text("NWS \(story.officeName) · updated \(story.updated.formatted(date: .abbreviated, time: .shortened)) (\(story.updated.ago))").font(.subheadline).foregroundStyle(.secondary)
                Button {
                    model.say(Announcement(date: Date(), category: .summary, title: story.title, spokenText: story.spoken, notify: false))
                } label: { Label("Read it", systemImage: "speaker.wave.2.fill") }.buttonStyle(.borderedProminent)
                if !story.summary.isEmpty { Text(story.summary) }
                if !story.pictureText.isEmpty { GroupBox("In the picture") { Text(story.pictureText).frame(maxWidth: .infinity, alignment: .leading) } }
            }
            .padding()
        }
        .navigationTitle("NWS \(story.officeName)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { WeatherStoryCenter.shared.opened(story) }
    }
}
