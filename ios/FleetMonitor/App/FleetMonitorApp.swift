import SwiftUI

@main
struct FleetMonitorApp: App {
    @State private var model = FleetModel.atLaunch()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
                .onOpenURL { model.open($0) }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            model.sceneIsActive = phase == .active
        }
    }
}

struct RootView: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            OverviewView()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .detail(let id): if let state = model.state(id) { DetailView(state: state) }
                    case .history(let id): HistoryView(machineID: id)
                    case .ai: AIUsageView()
                    }
                }
        }
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .settings(let route): SettingsView(start: route)
            case .link(let link): LinkConfirmView(link: link)
            case .pair(let pairing): PairConfirmView(pairing: pairing)
            case .badLink(let text): BadLinkView(text: text)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}
