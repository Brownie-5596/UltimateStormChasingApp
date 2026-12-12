import SwiftUI
import ChaseKit
import ChaseLogCore

/// Spec 06: the Chase tab (mark button, chase log, season, winter & recovery, guides, achievements).
/// Storm Radio's Chasers stays the foundation's section on this tab.
struct ChaseLogModule: AppModule {
    let manifest = ChaseLogInfo.manifest

    func sectionView(_ id: String) -> AnyView? {
        switch id {
        case ChaseLogInfo.Section.myChase: return AnyView(MyChaseView())
        case ChaseLogInfo.Section.log: return AnyView(ChaseLogListView())
        case ChaseLogInfo.Section.winter: return AnyView(WinterView())
        case ChaseLogInfo.Section.guides: return AnyView(GuidesView())
        case ChaseLogInfo.Section.achievements: return AnyView(AchievementsView())
        default: return nil
        }
    }

    func settingsView(_ id: String) -> AnyView? {
        id == ChaseLogInfo.settingsPage ? AnyView(ChaseLogSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == ChaseLogInfo.Job.tick { await ChaseLog.shared.tick() }
    }

    func start(services: ChaseServices) {
        ChaseLog.shared.start()
        // "My marks" and "Today's chase route" on the main Map (spec 20).
        ChaseMapFeeder.shared.start()
    }
}
