import SwiftUI

@main
struct CrossPulseApp: App {
    @State private var coordinator = CrossPulseCoordinator()

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
        }
    }
}
