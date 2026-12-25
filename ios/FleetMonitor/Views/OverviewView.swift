import SwiftUI

struct OverviewView: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice = model.vaultNotice {
                    Banner(icon: "lock", text: notice)
                }
                if model.nothingAnswers {
                    Banner(icon: "network.slash", text: "No machine answers. Check that Tailscale is connected on this iPhone.")
                }
                ForEach(model.machines) { state in
                    NavigationLink(value: state.id) { MachineCard(state: state) }
                        .buttonStyle(CardButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .overlay {
            if model.machines.isEmpty, model.vaultNotice == nil { EmptyFleet() }
        }
        .refreshable { await model.refresh() }
        .background(Theme.background)
        .navigationTitle("Fleet")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { model.sheet = .settings(nil) }
            }
        }
    }
}

struct Banner: View {
    var icon: String
    var text: String

    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(Theme.text)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.caution.opacity(0.14), in: .rect(cornerRadius: 12))
    }
}

private struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct EmptyFleet: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.good)
                    .accessibilityHidden(true)
                Text("No machines yet").font(.title2.weight(.semibold))
                Text("Install the agent on a machine in your tailnet. Then scan its setup code, or enter its address and token.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 8)
                Button { model.sheet = .settings(.scan) } label: {
                    Label("Scan setup code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                Button { model.sheet = .settings(.add) } label: {
                    Text("Add by hand").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
            }
            .frame(maxWidth: 340)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.background)
    }
}

struct MachineCard: View {
    var state: MachineState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Panel(title: state.machine.name, note: nil, accent: accent, isHeader: false) {
            header
            if state.problem != nil || state.isStale {
                ProblemNote(problem: state.problem, receivedAt: state.sample == nil ? nil : state.receivedAt)
            }
            if let sample = state.sample {
                VStack(alignment: .leading, spacing: 10) {
                    if !sample.warnings.isEmpty { WarningList(warnings: sample.warnings) }
                    figures(sample)
                }
                .opacity(state.isStale ? 0.4 : 1)
                .saturation(state.isStale ? 0.3 : 1)
            } else if state.problem == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Connecting").font(.footnote).foregroundStyle(Theme.dim)
                }
            }
        }
    }

    private var accent: Color {
        if state.problem != nil { return Theme.critical }
        return state.isOnline ? Theme.cpu : Theme.dim
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(state.isOnline ? Theme.good : state.problem == nil ? Theme.dim : Theme.critical)
                .frame(width: 8, height: 8)
            Text(statusText).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            if let sample = state.sample {
                Text("\(sample.host.osName) · up \(Units.duration(sample.host.uptime))")
                    .foregroundStyle(Theme.dim)
                    .opacity(state.isStale ? 0.6 : 1)
            } else {
                Text(state.machine.address.text).foregroundStyle(Theme.dim)
            }
            Image(systemName: "chevron.right").foregroundStyle(Theme.dim).accessibilityHidden(true)
        }
        .font(.small)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        if state.isOnline { return "online" }
        switch state.problem {
        case .unreachable, .blocked: return "offline"
        case .badToken, .agent: return "error"
        case nil: return state.sample == nil ? "connecting" : "stale"
        }
    }

    @ViewBuilder
    private func figures(_ sample: Sample) -> some View {
        DotGraph(series: state.history[.cpu], ceiling: 100, tint: .load)
            .frame(height: 30)
            .accessibilityHidden(true)
        MeterRow(label: "cpu", percent: sample.cpu.total,
                 detail: column("load " + Units.load(sample.cpu.load.first ?? 0).trimmed), spoken: "CPU")
        MeterRow(label: "mem", percent: sample.mem.usedPercent,
                 detail: column(Units.bytes(sample.mem.available).trimmed + " avail"), spoken: "Memory")
        if let disk = sample.mainDisk {
            MeterRow(label: "disk", percent: disk.usedPercent,
                     detail: column(Units.bytes(disk.free).trimmed + " free"), spoken: "Disk \(disk.mount)")
        }
        if let battery = sample.battery {
            MeterRow(label: "batt", percent: battery.percent,
                     detail: column(battery.stateText), spoken: "Battery", color: batteryColor(battery))
        }
        network(sample)
    }

    private func column(_ text: String) -> String { text.leftPad(14) }

    @ViewBuilder
    private func network(_ sample: Sample) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text("net ").foregroundStyle(Theme.dim)
            flow("arrow.down", Theme.network, sample.netDown)
            flow("arrow.up", Theme.upload, sample.netUp)
        }
        .font(.figure)
        .lineLimit(1)
        .accessibilityElement()
        .accessibilityLabel("Network")
        .accessibilityValue("down \(Units.rate(sample.netDown).trimmed), up \(Units.rate(sample.netUp).trimmed)")
    }

    private func flow(_ symbol: String, _ color: Color, _ value: Double) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(Units.rate(value)).foregroundStyle(Theme.text)
        }
    }
}

func batteryColor(_ battery: Sample.Battery) -> Color {
    guard battery.isDischarging else { return Theme.good }
    if battery.percent <= Limits.battery.critical { return Theme.critical }
    return battery.percent <= Limits.battery.caution ? Theme.caution : Theme.good
}
