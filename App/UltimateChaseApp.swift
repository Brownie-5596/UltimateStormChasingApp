import SwiftUI
import StormRadioCore

@main
struct UltimateChaseApp: App {
    @StateObject private var model = AppModel.shared
    @StateObject private var services = ChaseServices.shared

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .environmentObject(services)
                .onAppear {
                    NotificationService.shared.requestPermission()
                    services.start(model: model)
                }
        }
    }
}
