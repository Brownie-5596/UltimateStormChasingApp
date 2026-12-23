import ChaseKit

/// Every module in the app. Each module adds ONE line here (keep the list in spec-number order; don't reorder others).
@MainActor
enum AppModules {
    static let all: [AppModule] = [
        FoundationModule(),
        MapEngineModule(),
        // Add your module below, e.g. `LocalModule(),` (spec 04) or `ChaseLogModule(),` (spec 06).
        RoadsModule(),
        LocalModule(),
        ChaseLogModule(),
        MapToolsModule(),
        CoreCheckModule(),
        PlacesModule(),
        DashboardModule(),
        RadioPlusModule(),
        MapHazardsModule(),
    ]
}
