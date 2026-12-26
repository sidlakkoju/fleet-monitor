import SwiftUI

/// The menu bar panel: CPU and memory of every machine, polled only while it is open.
struct MenuPanel: View {
    @Environment(FleetModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.devices.isEmpty {
                Text(model.vaultNotice ?? "No machines yet").foregroundStyle(Theme.dim)
            } else if model.devices.count > 8 {
                ScrollView { rows }.frame(height: 480)
            } else {
                rows
            }
            if !model.aiAccounts.isEmpty {
                Divider()
                Button {
                    model.path = [.ai]
                    open()
                } label: {
                    AIUsageRows(accounts: model.aiAccounts)
                }
                .buttonStyle(CardButtonStyle())
            }
            Divider()
            HStack {
                Button("Open Fleety") { open() }
                Spacer()
                Button("Settings", systemImage: "gearshape") {
                    NSApp.activate()
                    openSettings()
                }
                .labelStyle(.iconOnly)
                .help("Settings")
                Button("Quit Fleety", systemImage: "power") { NSApp.terminate(nil) }
                    .labelStyle(.iconOnly)
                    .help("Quit Fleety")
            }
            .buttonStyle(.borderless)
        }
        .padding(14)
        .frame(width: 310)
        .background(VisibilityReader { model.menuIsOpen = $0 })
        .loadsAIUsage(while: model.menuIsOpen)
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(model.devices) { state in
                Button {
                    model.path = [.detail(state.id)]
                    open()
                } label: {
                    MenuRow(state: state)
                }
                .buttonStyle(CardButtonStyle())
            }
        }
    }

    private func open() {
        openWindow(id: MainWindow.id)
        NSApp.activate()
    }
}

private struct MenuRow: View {
    var state: MachineState

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                StatusDot(state: state)
                Text(state.machine.name).font(.panelTitle).foregroundStyle(Theme.text)
                Spacer(minLength: 8)
                Text(state.isOnline ? state.sample.map { "up \(Units.duration($0.host.uptime))" } ?? "" : state.statusText)
                    .font(.small).foregroundStyle(Theme.dim)
            }
            .lineLimit(1)
            if let sample = state.sample {
                Group {
                    MeterRow(label: "cpu", percent: sample.cpu.total, detail: "", spoken: "CPU")
                    MeterRow(label: "mem", percent: sample.mem.usedPercent, detail: "", spoken: "Memory")
                    if let energy = sample.energy { EnergyRow(energy: energy) }
                }
                .opacity(state.isStale ? 0.5 : 1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
