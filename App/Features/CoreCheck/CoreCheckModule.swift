import SwiftUI
import ChaseKit
import CoreCheckCore

/// Spec 27: how risky driving into a storm's core looks. Registered in `App/Modules/AppModules.swift`.
struct CoreCheckModule: AppModule {
    var manifest: ModuleManifest { CoreCheckInfo.manifest }

    func sectionView(_ id: String) -> AnyView? { id == CoreCheckInfo.section ? AnyView(CoreCheckView()) : nil }
    func settingsView(_ id: String) -> AnyView? { id == CoreCheckInfo.settingsPage ? AnyView(CoreCheckSettingsView()) : nil }

    func runJob(_ id: String, services: ChaseServices) async {
        if id == CoreCheckInfo.job { await CoreCheckCenter.shared.watchNearby() }
    }

    func start(services: ChaseServices) { CoreCheckCenter.shared.start(services: services) }
}
