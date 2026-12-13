import SwiftUI
import ChaseKit
import RadioPlusCore

/// Spec 12: Radio additions. New announcement types, storm-track ETAs, quiet hours, "ahead and to your left", the
/// home screen widget and the Live Activity. Registered in `App/Modules/AppModules.swift`.
struct RadioPlusModule: AppModule {
    let manifest = RadioPlusInfo.manifest

    func settingsView(_ id: String) -> AnyView? {
        id == RadioPlusInfo.settingsPage ? AnyView(RadioPlusSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        guard id == RadioPlusInfo.tickJob else { return }
        await RadioPlusCenter.shared.tick()
    }

    func start(services: ChaseServices) {
        RadioPlusCenter.shared.start()
    }
}
