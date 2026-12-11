import SwiftUI
import ChaseKit

/// Spec 00's own sections: Storm Radio's screens in their new tabs, plus placeholders other modules replace by
/// registering a section with the same id.
struct FoundationModule: AppModule {
    enum Section {
        static let feedLocal = "feed.local"
        static let dashboardProducts = "dashboard.products"
        static let dashboardPanels = "dashboard.panels"
        static let chaseMyChase = "chase.mychase"
        static let chaseChasers = "chase.chasers"
    }

    let manifest = ModuleManifest(
        id: "foundation",
        name: "Foundation",
        sections: [
            ModuleSection(id: Section.feedLocal, tab: .feed, title: "Local", systemImage: "megaphone", order: 0, isPlaceholder: true),
            ModuleSection(id: Section.dashboardProducts, tab: .dashboard, title: "Products", systemImage: "doc.text.magnifyingglass", order: 0),
            ModuleSection(id: Section.dashboardPanels, tab: .dashboard, title: "Panels", systemImage: "rectangle.3.group", order: 100, isPlaceholder: true),
            ModuleSection(id: Section.chaseMyChase, tab: .chase, title: "My chase", systemImage: "flag.checkered", order: 0, isPlaceholder: true),
            ModuleSection(id: Section.chaseChasers, tab: .chase, title: "Chasers", systemImage: "video.fill", order: 1000),
        ],
        jobs: [
            BackgroundJob(id: "foundation.track-prune", title: "Tidy old track days", everySeconds: 6 * 3600, dataUse: .none, onlyWhileMonitoring: false),
        ])

    /// Text for a placeholder section until its module is built.
    static func placeholderText(_ id: String) -> String {
        switch id {
        case Section.feedLocal: return "Coming soon: local reports"
        case Section.dashboardPanels: return "Coming soon: weather-wall panels, modes, and the night & photo section"
        case Section.chaseMyChase: return "Coming soon: the mark button, chase log, timers and recovery log"
        default: return "Coming soon"
        }
    }

    func sectionView(_ id: String) -> AnyView? {
        switch id {
        case Section.dashboardProducts: return AnyView(ProductsView())
        case Section.chaseChasers: return AnyView(ChasersView())
        default: return nil
        }
    }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == "foundation.track-prune" { services.track.prune() }
    }
}
