import SwiftUI

@main
struct TradeCheckApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(.indigo)
        }
    }
}

struct RootView: View {
    enum Tab: String { case trades, record, settings }

    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = Tab(rawValue: UserDefaults.standard.string(forKey: "startTab") ?? "") ?? .trades

    var body: some View {
        if model.source == .none {
            ConnectView()
        } else {
            TabView(selection: $tab) {
                TradesView()
                    .tabItem { Label("Trades", systemImage: "checklist") }
                    .tag(Tab.trades)
                RecordView()
                    .tabItem { Label("Record", systemImage: "chart.bar") }
                    .tag(Tab.record)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(Tab.settings)
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { Task { await model.refresh() } }
            }
            .task { await model.refresh() }
        }
    }
}
