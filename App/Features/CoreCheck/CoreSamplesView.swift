import SwiftUI
import UIKit
import StormRadioCore
import ChaseKit
import MapToolsCore
import CoreCheckCore

/// Your core samples and how radar's hail size compared.
@MainActor
final class CoreSamples: ObservableObject {
    static let shared = CoreSamples()
    let store = SampleStore(root: ChaseLog.root.appendingPathComponent("Core samples", isDirectory: true))
    @Published private(set) var list: [CoreSample] = []
    @Published private(set) var looking: Set<String> = []
    @Published var problem: String?

    private init() {
        let l = store.load()
        list = l.samples
        problem = l.problem
    }

    private func save() {
        do { try store.save(list); problem = nil } catch { problem = "The sample log couldn't be saved. \(error.localizedDescription)" }
    }

    func put(_ s: CoreSample) {
        list.removeAll { $0.id == s.id }
        list.append(s)
        list.sort { $0.time > $1.time }
        save()
    }

    func delete(_ s: CoreSample) {
        s.photos.forEach(store.deletePhoto)
        list.removeAll { $0.id == s.id }
        save()
    }

    /// Looks up what radar estimated there then, in NOAA's archive (four files, about 400 KB each before compression).
    func lookUp(_ id: String) async {
        guard let s = list.first(where: { $0.id == id }), s.point != nil, !looking.contains(id) else { return }
        looking.insert(id)
        defer { looking.remove(id) }
        let done = await Task.detached(priority: .utility) { () -> CoreSample? in
            let f = URLSessionFetcher(timeout: 25), h = CoreCheckCenter.headers
            var listings: [Data] = [], scans: [CoreScan] = []
            for u in s.archiveListings() { if let d = try? await f.get(u, headers: h) { listings.append(d) } }
            let files = s.archiveFiles(listings: listings)
            for u in files {
                guard let d = try? await f.get(u, headers: h), let c = try? CoreFeed.parse(d) else { return nil }
                scans.append(c)
            }
            var out = s
            out.compare(with: scans)
            return out.radarChecked ? out : nil
        }.value
        guard let done, let i = list.firstIndex(where: { $0.id == id }) else {
            problem = "Radar for that time couldn't be looked up. It can take a while to reach NOAA's archive: try again later."
            return
        }
        list[i].radarInches = done.radarInches
        list[i].radarTime = done.radarTime
        list[i].radarChecked = true
        save()
    }
}

struct CoreSamplesView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var samples = CoreSamples.shared
    @ObservedObject private var center = CoreCheckCenter.shared
    @State private var editing: CoreSample?

    var body: some View {
        List {
            Section {
                if center.mayBeMoving {
                    Text("Stop first, then add a sample.").foregroundStyle(.secondary)
                } else {
                    BigButton(title: "Add a sample", systemImage: "plus") { editing = CoreSample(time: Date(), point: center.goodPoint, hailInches: 0) }
                }
                if let p = samples.problem { Text(p).foregroundStyle(.orange) }
            } footer: { Text("Wait until the storm has passed before you get out to measure.") }
            if let sum = SampleSummary(samples.list) {
                Section { ForEach(sum.lines, id: \.self) { Text($0) } } header: { Text("Radar's hail size against yours") } footer: {
                    Text("For your information only. It never changes a verdict.")
                }
            }
            Section {
                if samples.list.isEmpty { Text("No samples yet.").foregroundStyle(.secondary) }
                ForEach(samples.list) { s in row(s) }
                    .onDelete { set in
                        let gone = set.map { samples.list[$0] }
                        for s in gone { samples.delete(s) }
                    }
            } header: { Text("Samples") }
        }
        .navigationTitle("Core samples")
        // Standing still, the device says nothing new unless it's asked: without this, "Add a sample" would go away.
        .task {
            while !Task.isCancelled {
                await center.here()
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .sheet(item: $editing) { SampleSheet(sample: $0) }
    }

    private func row(_ s: CoreSample) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { editing = s } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.hailInches > 0 ? "\(HailWords.inches(s.hailInches)) hail\(s.measured ? "" : " (by eye)")" : "No hail").font(.headline)
                    Text(s.time.formatted(date: .abbreviated, time: .shortened) + (s.place.isEmpty ? "" : ", \(s.place)")).foregroundStyle(.secondary)
                    if !s.damage.isEmpty { Text("Truck: \(s.damage)") }
                    Text(radar(s)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !s.photos.isEmpty { SamplePhotos(names: s.photos) }
            if !s.radarChecked, s.point != nil {
                Button { Task { await samples.lookUp(s.id) } } label: {
                    Label(samples.looking.contains(s.id) ? "Looking…" : "Look up radar's estimate", systemImage: "magnifyingglass").frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                .disabled(samples.looking.contains(s.id))
            }
        }
    }

    private func radar(_ s: CoreSample) -> String {
        if let r = s.radarInches { return "Radar's largest estimate there: \(HailWords.inches(r))" }
        if s.radarChecked { return "Radar had no storm there at that time." }
        return s.point == nil ? "No position saved, so radar can't be compared." : "Not compared with radar yet."
    }
}

private struct SamplePhotos: View {
    let names: [String]
    var onRemove: ((String) -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(names, id: \.self) { n in
                    if let ui = UIImage(contentsOfFile: CoreSamples.shared.store.photoURL(n).path) {
                        Image(uiImage: ui).resizable().scaledToFill().frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 8))
                            .contextMenu { if let onRemove { Button("Remove photo", systemImage: "trash", role: .destructive) { onRemove(n) } } }
                    }
                }
            }
        }
    }
}

private struct SampleSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var sample: CoreSample
    @State private var inches: Double?
    @State private var saved = false
    /// Photos added or taken out while this sheet is open: only final when you tap Save.
    @State private var added: [String] = []
    @State private var removed: [String] = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberField(title: "Largest hail", value: $inches, unit: "in", digits: 2, big: true)
                    Toggle("Measured with a ruler or calipers", isOn: $sample.measured)
                } footer: { Text("Enter 0 for no hail.") }
                Section {
                    DatePicker("When", selection: $sample.time, in: ...Date())
                    TextField("Place, like 3 E Ames", text: $sample.place)
                    if let p = sample.point {
                        LabeledContent("Position", value: String(format: "%.3f, %.3f", p.lat, p.lon))
                    } else { Text("No position saved. Radar can't be compared without one.").foregroundStyle(.secondary) }
                    if let you = CoreCheckCenter.shared.goodPoint {
                        Button { sample.point = you } label: { Label("Use where I am now", systemImage: "location").frame(minHeight: 44) }
                    }
                }
                Section {
                    TextField("Truck damage (dents, glass)", text: $sample.damage, axis: .vertical)
                    TextField("Notes", text: $sample.notes, axis: .vertical)
                    PhotoAddButton { d in
                        guard let j = ChaseLog.jpeg(d), let n = CoreSamples.shared.store.savePhoto(j) else { return }
                        sample.photos.append(n)
                        added.append(n)
                    }
                    .frame(minHeight: 44)
                    if !sample.photos.isEmpty {
                        SamplePhotos(names: sample.photos) { n in
                            sample.photos.removeAll { $0 == n }
                            removed.append(n)
                        }
                    }
                }
            }
            .navigationTitle("Core sample")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(inches == nil) }
            }
        }
        .onAppear { if CoreSamples.shared.list.contains(where: { $0.id == sample.id }) { inches = sample.hailInches } }
        .onDisappear { (saved ? removed : added).forEach(CoreSamples.shared.store.deletePhoto) }
    }

    private func save() {
        guard let inches, inches >= 0 else { return }
        var s = sample
        s.hailInches = inches
        // Another time or place needs another look at radar.
        if let old = CoreSamples.shared.list.first(where: { $0.id == s.id }), old.time != s.time || old.point != s.point {
            s.radarChecked = false
            s.radarInches = nil
            s.radarTime = nil
        }
        CoreSamples.shared.put(s)
        saved = true
        dismiss()
    }
}
