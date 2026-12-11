import SwiftUI
import ChaseKit

/// A tab made of module sections (Dashboard, Chase): a row of big section buttons on top, the chosen section below.
/// Sections come from the module registry, so a new module shows up here without touching this file.
struct SectionedTabView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices
    let tab: AppTab

    private var sections: [TabSection] { services.registry.sections(for: tab) }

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
    let sections: [TabSection]
    @Binding var selection: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sections) { s in
                        let on = s.id == selection
                        Button {
                            selection = s.id
                        } label: {
                            Label(s.title, systemImage: s.systemImage)
                                .font(.callout.weight(on ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(on ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                .foregroundStyle(on ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .id(s.id)
                        .accessibilityAddTraits(on ? .isSelected : [])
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
