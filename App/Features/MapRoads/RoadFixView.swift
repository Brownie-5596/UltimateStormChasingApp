import SwiftUI
import ChaseKit
import StormRadioCore
import MapCore
import RoadsCore

/// "Fix this road": opened from a road's card on the map (or from the list of fixes). Saves on the iPad, works
/// offline, and is exported for the data factory from Settings › Chase modules › Roads & driving alerts.
struct RoadFixView: View {
    let request: RoadFixRequest
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var center = RoadsCenter.shared
    @State private var kind: RoadCorrection.Kind?
    @State private var note = ""
    @State private var loaded = false

    private var existing: RoadCorrection? {
        guard let id = request.correctionID else { return nil }
        return center.corrections.all.first { $0.id == id }
    }

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        Form {
            Section {
                LabeledContent("Road", value: existing?.roadName ?? request.name ?? "No name on the map")
                if let m = existing?.mapClass ?? request.mapClass {
                    LabeledContent("The map says", value: m.title)
                }
                if let e = existing, e.isSuggestion {
                    Text(e.note).foregroundStyle(.secondary)
                }
            }

            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(RoadCorrection.Kind.allCases) { k in
                        Button { kind = k } label: {
                            Label(k.title, systemImage: k.systemImage)
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .foregroundStyle(kind == k ? .white : .primary)
                                .background(RoundedRectangle(cornerRadius: 10)
                                    .fill(kind == k ? Color(mapHex: k.color) : Color.secondary.opacity(0.15)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(kind == k ? .isSelected : [])
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("This road is")
            } footer: {
                Text("Surface fixes recolor this piece of road right away. Closed and impassable-when-wet marks give a driving alert when you're heading toward them.")
            }

            Section("Note (optional)") {
                TextField("e.g. washed out at the creek", text: $note, axis: .vertical)
            }

            Section {
                Button {
                    save()
                } label: {
                    Label(existing?.isSuggestion == true ? "Keep this fix" : "Save", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .disabled(kind == nil)
                if let e = existing {
                    Button(role: .destructive) {
                        center.removeCorrection(e.id)
                        dismiss()
                    } label: {
                        Label(e.isSuggestion ? "Wrong, throw it away" : "Remove this fix", systemImage: "trash")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
            }
        }
        .navigationTitle(existing == nil ? "Fix this road" : (existing!.isSuggestion ? "Suggested fix" : "Your road fix"))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let e = existing {
                kind = e.kind
                note = e.isSuggestion ? "" : e.note
            }
        }
    }

    private func save() {
        guard let kind else { return }
        if let e = existing, e.isSuggestion {
            if !note.isEmpty {
                var c = e
                c.note = note
                c.kind = kind
                c.accepted = true
                center.addCorrection(c)
            } else {
                center.acceptSuggestion(e.id, as: kind)
            }
        } else {
            let base = existing
            let c = RoadCorrection(id: base?.id ?? UUID().uuidString, created: base?.created ?? Date(),
                                   point: base?.point ?? request.point, kind: kind,
                                   wayID: base?.wayID ?? request.wayID, edgeID: base?.edgeID ?? request.edgeID,
                                   roadName: base?.roadName ?? request.name, mapClass: base?.mapClass ?? request.mapClass,
                                   note: note, state: base?.state ?? request.state)
            center.addCorrection(c)
        }
        dismiss()
    }
}

/// Every fix and suggestion, newest first.
struct RoadFixesListView: View {
    @ObservedObject private var center = RoadsCenter.shared
    @State private var confirmClear = false

    var body: some View {
        let _ = center.correctionsRevision
        let suggestions = center.corrections.suggestions
        let marks = center.corrections.marks
        List {
            if marks.isEmpty && suggestions.isEmpty {
                ContentUnavailableView("No road fixes yet", systemImage: "pencil.and.outline",
                                       description: Text("On the map, tap a road, then Fix this road."))
            }
            if !suggestions.isEmpty {
                Section {
                    ForEach(suggestions) { c in row(c) }
                    Button("Throw away all suggestions", role: .destructive) { confirmClear = true }
                } header: {
                    Text("Suggested by the iPad's motion")
                } footer: {
                    Text("Open one to keep or throw it away. They're also on the map as faint dots with a question mark.")
                }
            }
            if !marks.isEmpty {
                Section("Your fixes") {
                    ForEach(marks) { c in row(c) }
                        .onDelete { idx in for i in idx { center.removeCorrection(marks[i].id) } }
                }
            }
        }
        .navigationTitle("My road fixes")
        .confirmationDialog("Throw away all \(suggestions.count) suggestions?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Throw them away", role: .destructive) { center.clearSuggestions() }
        }
    }

    private func row(_ c: RoadCorrection) -> some View {
        NavigationLink {
            RoadFixView(request: RoadFixRequest(point: c.point, correctionID: c.id))
        } label: {
            HStack(spacing: 12) {
                Image(systemName: c.kind.systemImage)
                    .foregroundStyle(Color(mapHex: c.kind.color))
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.isSuggestion ? "\(c.kind.title)?" : c.kind.title).font(.body.weight(.semibold))
                    Text([c.roadName, c.mapClass.map { "map said \($0.title.lowercased())" }, c.created.ago]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                    if !c.note.isEmpty { Text(c.note).font(.caption).foregroundStyle(.secondary) }
                }
            }
            .padding(.vertical, 4)
        }
    }
}
