import SwiftUI
import StormRadioCore
import ChaseKit

/// The five tabs: Radio | Feed | Map | Dashboard | Chase (owned by spec 00; keep changes here tiny).
/// Settings stays a sheet (the gear on the Radio tab).
struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var services: ChaseServices

    var body: some View {
        TabView(selection: $model.selectedTab) {
            RadioView()
                .tabItem { Label(AppTab.radio.title, systemImage: AppTab.radio.systemImage) }
                .tag(AppTab.radio)
            FeedView()
                .tabItem { Label(AppTab.feed.title, systemImage: AppTab.feed.systemImage) }
                .tag(AppTab.feed)
            MapTab()
                .tabItem { Label(AppTab.map.title, systemImage: AppTab.map.systemImage) }
                .tag(AppTab.map)
            SectionedTabView(tab: .dashboard)
                .tabItem { Label(AppTab.dashboard.title, systemImage: AppTab.dashboard.systemImage) }
                .tag(AppTab.dashboard)
            SectionedTabView(tab: .chase)
                .tabItem { Label(AppTab.chase.title, systemImage: AppTab.chase.systemImage) }
                .tag(AppTab.chase)
        }
        // Glance mode: everything at least accessibility-size text while driving (a range, so no view is rebuilt).
        .dynamicTypeSize(services.chase.display.glanceMode ? DynamicTypeSize.accessibility1...DynamicTypeSize.accessibility5
                                                           : DynamicTypeSize.xSmall...DynamicTypeSize.accessibility5)
        .overlay(alignment: .top) { FlashBanner() }
        .sheet(isPresented: $model.settingsPresented) {
            SettingsView().environmentObject(model).environmentObject(services)
        }
        .sheet(isPresented: Binding(get: { model.scanner.browserPresented }, set: { model.scanner.browserPresented = $0 }),
               onDismiss: { model.scanner.browserClosed() }) {
            ScannerBrowserView().environmentObject(model)
        }
    }
}
