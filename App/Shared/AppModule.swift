import SwiftUI
import ChaseKit

/// How a module plugs into the app (the app-side half of ChaseKit's `ModuleManifest`).
///
/// A module declares a `ModuleManifest` (pure data, Linux-testable) and returns views for the ids it declared.
/// Register it with one line in `App/Modules/AppModules.swift`. See docs/ARCHITECTURE.md.
@MainActor
protocol AppModule {
    var manifest: ModuleManifest { get }
    /// The view for one of this module's tab sections (`manifest.sections`). Shown inside the tab's section host.
    /// Dashboard and Chase sections bring their own `NavigationStack`; the Feed › Local section must not (it is shown
    /// inside Feed's).
    func sectionView(_ id: String) -> AnyView?
    /// The page for one of this module's settings pages (`manifest.settingsPages`). Shown inside Settings' NavigationStack.
    func settingsView(_ id: String) -> AnyView?
    /// Runs one of this module's background jobs (`manifest.jobs`). Called off the tick loop; don't block.
    func runJob(_ id: String, services: ChaseServices) async
    /// Called once at app launch, after every module is registered.
    func start(services: ChaseServices)
}

extension AppModule {
    func sectionView(_ id: String) -> AnyView? { nil }
    func settingsView(_ id: String) -> AnyView? { nil }
    func runJob(_ id: String, services: ChaseServices) async {}
    func start(services: ChaseServices) {}
}
