import SwiftUI

@main
struct HermesAssistantApp: App {
    @StateObject private var settings = RelaySettings()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(settings)
        }
    }
}
