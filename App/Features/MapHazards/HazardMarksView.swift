import SwiftUI
import ChaseKit
import StormRadioCore
import HazardsCore

/// Your "muddy here" and "water over the road" marks. Opened from a map card with a new one to save.
struct HazardMarksView: View {
    /// The spot you tapped, not saved yet.
    let new: HazardMark?
    @ObservedObject private var center = HazardsCenter.shared
    @State private var saved = false
    @State private var problem = false

    var body: some View {
        let _ = center.revision
        List {
            if let new {
                Section {
                    if saved {
                        Label("Saved", systemImage: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
                    } else {
                        Button {
                            saved = center.addMark(new)
                            problem = !saved
                        } label: {
                            Label("Save: \(new.kind.title)", systemImage: new.kind.symbol).font(.title3).frame(maxWidth: .infinity, minHeight: 56)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } footer: {
                    Text(new.kind == .muddy ? "For 3 days this road counts as likely muddy unless the ground freezes, and as slow for Escape and Intercept. After that, rain here raises the estimate sooner."
                         : "For 2 days you're warned when you drive toward it, and Escape and Intercept go around it. After that, less rain is needed for a warning here.")
                }
            }
            Section {
                ForEach(center.marks.all.sorted { $0.at > $1.at }) { m in
                    HStack(spacing: 14) {
                        Image(systemName: m.kind.symbol).font(.title2).foregroundStyle(m.kind == .muddy ? .brown : .blue).frame(width: 36)
                        VStack(alignment: .leading) {
                            Text(m.kind.title).font(.headline)
                            Text("\(HazardWords.ago(Date().timeIntervalSince(m.at))), \(String(format: "%.4f, %.4f", m.point.lat, m.point.lon))").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) { problem = !center.removeMark(m.id) } label: { Label("Remove", systemImage: "trash").padding(.vertical, 6) }.buttonStyle(.bordered)
                    }
                }
            } header: {
                Text("My marks")
            } footer: {
                Text(center.marks.all.isEmpty ? "None yet. Zoom in on the map, tap an unpaved road, then tap Muddy here or Water over the road here." : "Kept only on this iPad.")
            }
        }
        .navigationTitle("Mud and water marks")
        .alert("Couldn't save your marks", isPresented: $problem) { Button("OK", role: .cancel) {} } message: { Text("The change may be lost when the app closes. Try again.") }
    }
}
