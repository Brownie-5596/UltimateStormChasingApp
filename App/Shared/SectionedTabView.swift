import SwiftUI
import UIKit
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
        .modifier(FloatingTabBarClearance(active: sections.count > 1))
    }
}

/// On the iPad (iPadOS 18 and later) the tab bar floats at the top of the screen, in the row a navigation bar would
/// use, and the screen's safe area doesn't include it. The section buttons have no navigation bar of their own, so
/// this moves them (and everything under them) down below the tab bar. On the iPhone and in narrow Split View the tab
/// bar is at the bottom and nothing moves. If iOS already keeps the content clear of the tab bar, nothing moves either.
struct FloatingTabBarClearance: ViewModifier {
    var active = true
    @Environment(\.horizontalSizeClass) private var hSize
    /// Height of the floating tab bar's row.
    static let rowHeight: CGFloat = 52

    func body(content: Content) -> some View {
        GeometryReader { geo in
            content
                .padding(.top, extra(topInset: geo.safeAreaInsets.top))
                .background(alignment: .top) {
                    Rectangle().fill(.bar)
                        .frame(height: extra(topInset: geo.safeAreaInsets.top))
                        .ignoresSafeArea(edges: .top)
                }
        }
    }

    private func extra(topInset: CGFloat) -> CGFloat {
        guard active, #available(iOS 18, *), UIDevice.current.userInterfaceIdiom == .pad, hSize == .regular else { return 0 }
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }?.safeAreaInsets.top ?? topInset
        // Already below the tab bar (the safe area includes it): leave it.
        if topInset > window + Self.rowHeight / 2 { return 0 }
        return Self.rowHeight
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
