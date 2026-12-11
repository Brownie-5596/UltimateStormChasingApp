import SwiftUI
import ChaseKit

/// A tab made of module sections (Dashboard, Chase): a row of big section buttons on top, the chosen section below.
/// Sections come from the module registry, so a new module shows up here without touching this file.
struct SectionedTabView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    let tab: AppTab

    private var sections: [ModuleSection] { services.registry.sections(for: tab) }

    private var selection: Binding<String> {
        Binding(
            get: {
                let chosen = model.sectionSelection[tab]
                return sections.contains(where: { $0.id == chosen }) ? chosen! : (sections.first?.id ?? "")
            },
            set: { model.sectionSelection[tab] = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            if sections.count > 1 {
                SectionBar(sections: sections, selection: selection)
                Divider()
            }
            ModuleSectionHost(sectionID: selection.wrappedValue)
                .id(selection.wrappedValue)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The row of section buttons: big touch targets, scrolls sideways when there are many.
struct SectionBar: View {
    let sections: [ModuleSection]
    @Binding var selection: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sections) { s in
                        SectionChip(section: s, selected: s.id == selection) { selection = s.id }
                            .id(s.id)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
            }
            .onChange(of: selection) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .background(.bar)
    }
}

/// One section button (44 pt tall, filled when selected).
struct SectionChip: View {
    let section: ModuleSection
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(section.title, systemImage: section.systemImage)
                .font(selected ? .callout.weight(.semibold) : .callout)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(Capsule().fill(fill))
                .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fill: Color { selected ? Color.accentColor : Color.secondary.opacity(0.15) }
}

/// Shows a registered section's view, or a "coming soon" placeholder until its module exists.
struct ModuleSectionHost: View {
    @EnvironmentObject var services: ChaseServices
    let sectionID: String
    /// Inside another NavigationStack (Feed › Local): don't add one.
    var embedded = false

    var body: some View {
        if let view = services.view(forSection: sectionID) {
            view
        } else if embedded {
            PlaceholderSection(sectionID: sectionID)
        } else {
            NavigationStack {
                PlaceholderSection(sectionID: sectionID)
                    .navigationTitle(title)
            }
        }
    }

    private var title: String {
        services.registry.owner(ofSection: sectionID)?.sections.first { $0.id == sectionID }?.title ?? ""
    }
}

struct PlaceholderSection: View {
    @EnvironmentObject var services: ChaseServices
    let sectionID: String

    var body: some View {
        let section = services.registry.owner(ofSection: sectionID)?.sections.first { $0.id == sectionID }
        ContentUnavailableView {
            Label(section?.title ?? "Coming soon", systemImage: section?.systemImage ?? "hammer")
        } description: {
            Text(FoundationModule.placeholderText(sectionID))
        }
    }
}
