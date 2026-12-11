import SwiftUI
import StormRadioCore

@main
struct StormRadioApp: App {
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onAppear { NotificationService.shared.requestPermission() }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TabView(selection: $model.selectedTab) {
            RadioView()
                .tabItem { Label("Radio", systemImage: "dot.radiowaves.left.and.right") }
                .tag(AppModel.Tab.radio)
            FeedView()
                .tabItem { Label("Feed", systemImage: "list.bullet.rectangle") }
                .tag(AppModel.Tab.feed)
            ChasersView()
                .tabItem { Label("Chasers", systemImage: "video.fill") }
                .tag(AppModel.Tab.chasers)
            ProductsView()
                .tabItem { Label("Products", systemImage: "doc.text.magnifyingglass") }
                .tag(AppModel.Tab.products)
            MapScreen()
                .tabItem { Label("Map", systemImage: "map") }
                .tag(AppModel.Tab.map)
        }
        .overlay(alignment: .top) { FlashBanner() }
        .sheet(isPresented: $model.settingsPresented) {
            SettingsView().environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { model.scanner.browserPresented }, set: { model.scanner.browserPresented = $0 }),
               onDismiss: { model.scanner.browserClosed() }) {
            ScannerBrowserView().environmentObject(model)
        }
    }
}
