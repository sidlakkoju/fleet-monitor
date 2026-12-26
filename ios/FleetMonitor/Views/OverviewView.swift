import SwiftUI

struct OverviewView: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        Group {
            if model.machines.isEmpty, model.vaultNotice == nil { EmptyFleet() } else { cards }
        }
        .background(Theme.background)
        .navigationTitle("Fleety")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.sheet = .settings(nil) }
            }
        }
    }

    private var energyText: String {
        let energies = model.machines.filter(\.isOnline).compactMap { $0.sample?.energy }
        guard !energies.isEmpty else { return "" }
        return "\(Units.watts(energies.reduce(0) { $0 + $1.watts }).trimmed) · today \(Units.energy(energies.reduce(0) { $0 + $1.todayWh }))"
    }

    private var cards: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice = model.vaultNotice {
                    Banner(icon: "lock", text: notice)
                }
                if model.nothingAnswers {
                    Banner(icon: "network.slash", text: "No machine answers. Check that Tailscale is connected on this \(Device.name).")
                }
                if !model.machines.isEmpty {
                    HistoryLink(route: .history(nil), title: "energy", detail: energyText)
                }
                AIUsageCard()
                ForEach(model.machines) { state in
                    NavigationLink(value: Route.detail(state.id)) { MachineCard(state: state) }
                        .buttonStyle(CardButtonStyle())
                        .contextMenu {
                            Button("Share…", systemImage: "square.and.arrow.up") { model.sheet = .settings(.share(state.id)) }
                        }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh() }
        .loadsAIUsage(while: model.historyMayLoad)
    }
}
