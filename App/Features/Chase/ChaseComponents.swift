import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import ChaseLogCore

/// A rounded card used across the Chase tab.
struct ChaseCard<Content: View>: View {
    var title: String?
    var systemImage: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Label(title, systemImage: systemImage ?? "circle").font(.headline)
            }
            content
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
    }
}

/// A number with a small caption ("62 mi" / "miles").
struct StatTile: View {
    let value: String
    let caption: String
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
            Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemBackground)))
    }
}

/// A grid of stat tiles that fits the width.
struct StatGrid<Content: View>: View {
    var minWidth: CGFloat = 130
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 8)], spacing: 8) { content }
    }
}

/// A big full-width button (at least 56 pt tall).
struct BigButton: View {
    let title: String
    let systemImage: String
    var tint: Color = .accentColor
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 56)
        }
        .buttonStyle(.borderedProminent)
        .tint(tint)
    }
}

/// A text field for an optional number ("" = nil).
struct NumberField: View {
    let title: String
    @Binding var value: Double?
    var unit: String = ""
    var digits: Int = 2
    /// A big box (title above, large digits): for fields you fill in with cold hands.
    var big = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if big { bigBody } else { rowBody }
        }
        .onAppear { text = format(value) }
        .onChange(of: value) { _, v in
            // Filled in from elsewhere (nearest station, last Kestrel): show it.
            if !focused, v != parse(text) { text = format(v) }
        }
    }

    private var rowBody: some View {
        HStack {
            Text(title)
            Spacer()
            field
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 140)
            if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
        }
    }

    private var bigBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                field
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                if !unit.isEmpty { Text(unit).font(.title3).foregroundStyle(.secondary) }
            }
        }
        .padding(12)
        .frame(minWidth: 150, minHeight: 84, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(focused ? Color.accentColor : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    private var field: some View {
        // The unit is shown once, next to the box, never also as the placeholder.
        TextField("—", text: $text)
            .keyboardType(.numbersAndPunctuation)
            .focused($focused)
            .onChange(of: text) { _, t in
                let cleaned = t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "$", with: "").trimmingCharacters(in: .whitespaces)
                if cleaned.isEmpty { value = nil } else if let v = Double(cleaned) { value = v }
            }
    }

    private func parse(_ t: String) -> Double? {
        Double(t.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
    }

    private func format(_ v: Double?) -> String { v.map { Fmt.number($0, digits: digits) } ?? "" }
}

/// Picks photos from the library and hands back their data.
struct PhotoAddButton: View {
    var title = "Add photos"
    let onData: (Data) -> Void
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        PhotosPicker(selection: $items, maxSelectionCount: 10, matching: .images) {
            Label(title, systemImage: "photo.badge.plus")
        }
        .onChange(of: items) { _, list in
            guard !list.isEmpty else { return }
            Task {
                for item in list {
                    if let data = try? await item.loadTransferable(type: Data.self) { onData(data) }
                }
                items = []
            }
        }
    }
}

/// Thumbnails of saved photos (tap to view, long-press to remove).
struct PhotoStrip: View {
    let photos: [PhotoRef]
    var onRemove: ((PhotoRef) -> Void)?
    @State private var viewing: PhotoRef?

    var body: some View {
        if !photos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(photos) { p in
                        thumb(p)
                            .onTapGesture { viewing = p }
                            .contextMenu {
                                if let onRemove { Button("Remove photo", systemImage: "trash", role: .destructive) { onRemove(p) } }
                            }
                    }
                }
            }
            .sheet(item: $viewing) { p in
                NavigationStack {
                    image(p).resizable().scaledToFit()
                        .navigationTitle(p.kind == .general ? "Photo" : p.kind.rawValue.capitalized)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { viewing = nil } } }
                }
            }
        }
    }

    private func image(_ p: PhotoRef) -> Image {
        if let ui = UIImage(contentsOfFile: ChaseLog.shared.store.photoURL(p.fileName).path) { return Image(uiImage: ui) }
        return Image(systemName: "photo")
    }

    private func thumb(_ p: PhotoRef) -> some View {
        image(p).resizable().scaledToFill()
            .frame(width: 96, height: 96).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomLeading) {
                if p.kind != .general {
                    Text(p.kind.rawValue.capitalized).font(.caption2.bold()).padding(3).background(.ultraThinMaterial, in: Capsule()).padding(4)
                }
            }
    }
}

/// "Save to a folder…": the iOS folder picker (Files, iCloud Drive, Google Drive…) for export files.
struct FolderExportPicker: UIViewControllerRepresentable {
    let urls: [URL]
    var onDone: () -> Void = {}

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forExporting: urls, asCopy: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onDone: () -> Void
        init(onDone: @escaping () -> Void) { self.onDone = onDone }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { onDone() }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onDone() }
    }
}

/// Export buttons: share sheet and "save to a folder" for a set of files.
struct ExportButtons: View {
    let label: String
    let makeFiles: () -> [URL]
    @State private var files: [URL] = []
    @State private var pickFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if files.isEmpty {
                Button { files = makeFiles() } label: { Label("Prepare \(label)", systemImage: "square.and.arrow.up.on.square") }
            } else {
                ShareLink(items: files) { Label("Share \(label) (\(files.count) file\(files.count == 1 ? "" : "s"))", systemImage: "square.and.arrow.up") }
                Button { pickFolder = true } label: { Label("Save to a folder…", systemImage: "folder.badge.plus") }
                Button { files = makeFiles() } label: { Label("Make them again", systemImage: "arrow.clockwise") }.font(.footnote)
            }
        }
        .sheet(isPresented: $pickFolder) { FolderExportPicker(urls: files) { pickFolder = false } }
    }
}

extension Date {
    /// "4:32:10 PM".
    var chaseLogClockSeconds: String { formatted(date: .omitted, time: .standard) }
    /// "4:32 PM".
    var chaseLogClock: String { formatted(date: .omitted, time: .shortened) }
}

/// Minutes and seconds since a date, updated every second ("12:04").
struct ElapsedText: View {
    let since: Date
    var font: Font = .system(size: 44, weight: .bold, design: .rounded)

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(Self.text(ctx.date.timeIntervalSince(since))).font(font).monospacedDigit()
        }
    }

    static func text(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        let h = s / 3600, m = (s % 3600) / 60, sec = s % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}
