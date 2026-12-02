import SwiftUI

struct ContentView: View {
    @Bindable var coordinator: CrossPulseCoordinator
    @State private var selectedTab: Tab = .live

    enum Tab: Hashable {
        case live
        case health
        case watch
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            LiveDashboardView(
                coordinator: coordinator,
                onSelectWatchTab: { selectedTab = .watch },
                onSelectHealthTab: { selectedTab = .health }
            )
            .tabItem {
                Label("Live", systemImage: "waveform.path.ecg")
            }
            .tag(Tab.live)

            HealthHistoryView(coordinator: coordinator)
                .tabItem {
                    Label("Apple Health", systemImage: "heart.text.square.fill")
                }
                .tag(Tab.health)

            ConnectionSettingsView(coordinator: coordinator)
                .tabItem {
                    Label("Watch", systemImage: "applewatch.radiowaves.left.and.right")
                }
                .tag(Tab.watch)
        }
        .task {
            await coordinator.bootstrap()
        }
    }
}

#Preview {
    ContentView(coordinator: CrossPulseCoordinator())
}
