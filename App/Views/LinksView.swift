import SwiftUI
import UIKit
import StormRadioCore

/// One-tap links for where you are: your NWS office, radar, SPC pages, models, reports, scanners and your own links.
struct LinksView: View {
    @EnvironmentObject var model: AppModel

    private var links: [ResourceLink] { ResourceLinks.builtIn + model.settings.general.links }

    private var groups: [String] {
        var out: [String] = []
        for l in links where !out.contains(l.group) { out.append(l.group) }
        return out
    }

    var body: some View {
        let ctx = model.linkContext
        List {
            if ctx.point == nil {
                Text("Links for your NWS office and radar appear once Storm Radio knows where you are.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else if let c = ctx.county {
                Text("For \(c.displayName)\(ctx.office.map { " · NWS \($0)" } ?? "")\(ctx.radar.map { " · radar \($0)" } ?? "")")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.self) { g in
                Section(g) {
                    ForEach(links.filter { $0.group == g }) { l in row(l, ctx) }
                }
            }
            Section {
                NavigationLink { CustomLinksView() } label: { Label("Add or edit my links", systemImage: "plus.circle") }
            } footer: {
                Text("Your links can include {lat}, {lon}, {office}, {radar}, {county}, {state} and more, filled in from where you are.")
            }
        }
        .navigationTitle("Links")
    }

    @ViewBuilder private func row(_ l: ResourceLink, _ ctx: LinkContext) -> some View {
        let title = ResourceLinks.title(l, ctx)
        if l.id == "broadcastify-state", let st = ctx.state.flatMap(CountyDirectory.stateFIPS) {
            Button { model.scanner.openState(st) } label: { Label(title, systemImage: "antenna.radiowaves.left.and.right") }
        } else if let url = ResourceLinks.resolve(l, ctx) {
            Link(destination: url) {
                HStack {
                    Label(title, systemImage: "safari")
                    Spacer()
                    Text(url.host ?? "").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .contextMenu {
                Button { UIPasteboard.general.url = url } label: { Label("Copy link", systemImage: "doc.on.doc") }
                ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? l.title : title).foregroundStyle(.secondary)
                Text("Needs your location").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

/// Settings for your own links.
struct CustomLinksView: View {
    @EnvironmentObject var model: AppModel
    @State private var editing: ResourceLink?

    var body: some View {
        List {
            Section {
                ForEach(model.settings.general.links) { l in
                    Button { editing = l } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.title).foregroundStyle(.primary)
                            Text(l.url).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            Text(l.group).font(.caption2).foregroundStyle(.blue)
                        }
                    }
                }
                .onDelete { model.settings.general.links.remove(atOffsets: $0) }
                .onMove { model.settings.general.links.move(fromOffsets: $0, toOffset: $1) }
                Button { editing = ResourceLink(title: "", url: "https://", group: "My links") } label: {
                    Label("Add a link", systemImage: "plus.circle.fill")
                }
            } footer: {
                Text("Placeholders: {lat} {lon} {office} {office_lower} {radar} {radar3} {state} {state_lower} {state_fips} {county} {fips}. Example: https://www.weather.gov/{office_lower}/ — or a TV station's live stream, your county emergency management page, a chat…")
            }
        }
        .navigationTitle("My links")
        .toolbar { EditButton() }
        .sheet(item: $editing) { link in
            LinkEditor(link: link) { saved in
                if let i = model.settings.general.links.firstIndex(where: { $0.id == saved.id }) {
                    model.settings.general.links[i] = saved
                } else {
                    model.settings.general.links.append(saved)
                }
            }
        }
    }
}

struct LinkEditor: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var link: ResourceLink
    var onSave: (ResourceLink) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $link.title)
                    TextField("https://…", text: $link.url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Heading", text: $link.group)
                }
                Section("Preview") {
                    if let u = ResourceLinks.resolve(link, model.linkContext) {
                        Text(u.absoluteString).font(.caption).textSelection(.enabled)
                    } else {
                        Text("Fills in once your location is known.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if link.group.trimmingCharacters(in: .whitespaces).isEmpty { link.group = "My links" }
                        onSave(link)
                        dismiss()
                    }
                    .disabled(link.title.trimmingCharacters(in: .whitespaces).isEmpty || !link.url.lowercased().hasPrefix("http"))
                }
            }
        }
    }
}
