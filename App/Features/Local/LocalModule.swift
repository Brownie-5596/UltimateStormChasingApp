import SwiftUI
import ChaseKit
import LocalCore

/// Spec 04: Feed › Local (local reports, who-to-call, report formatter). Registered in `App/Modules/AppModules.swift`.
struct LocalModule: AppModule {
    let manifest = LocalInfo.manifest

    func sectionView(_ id: String) -> AnyView? {
        id == LocalInfo.feedSection ? AnyView(LocalFeedView()) : nil
    }

    func settingsView(_ id: String) -> AnyView? {
        id == LocalInfo.settingsPage ? AnyView(LocalSettingsView()) : nil
    }

    func runJob(_ id: String, services: ChaseServices) async {
        switch id {
        case LocalInfo.pollJob:
            await LocalStore.shared.refresh(services: services, model: AppModel.shared)
        case LocalInfo.historyJob:
            LocalStore.shared.history.prune(keepDays: services.chase.module(LocalSettings.self).keepHistoryDays)
        case LocalInfo.positionJob:
            await EngineConnection.shared.sendPosition(model: AppModel.shared, services: services)
            await EngineConnection.shared.sendVotes()
        default:
            break
        }
    }

    func start(services: ChaseServices) {
        LocalStore.shared.loadRecentHistory()
        // The "Local reports" layer on the main Map (spec 20).
        LocalMapFeeder.shared.start()
        EngineConnection.shared.watchSpeech(AppModel.shared.speech)
    }
}
