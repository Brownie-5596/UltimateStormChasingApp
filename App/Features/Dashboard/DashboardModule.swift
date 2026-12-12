import SwiftUI
import ChaseKit
import DashboardCore

/// Spec 11: the Dashboard tab's weather wall (replaces the foundation's "Panels" placeholder) and the night & photo
/// section. Storm Radio's Products section stays the foundation's. Registered in `App/Modules/AppModules.swift`.
struct DashboardModule: AppModule {
    let manifest = DashboardInfo.manifest

    func sectionView(_ id: String) -> AnyView? {
        switch id {
        case DashboardInfo.wallSection: return AnyView(WeatherWallView())
        case DashboardInfo.nightSection: return AnyView(NightPhotoView())
        default: return nil
        }
    }

    func settingsView(_ id: String) -> AnyView? {
        id == DashboardInfo.settingsPage ? AnyView(DashboardSettingsView()) : nil
    }

    func start(services: ChaseServices) {
        DashboardStore.shared.start()
    }
}
