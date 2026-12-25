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

    private var cards: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice = model.vaultNotice {
                    Banner(icon: "lock", text: notice)
                }
                if model.nothingAnswers {
                    Banner(icon: "network.slash", text: "No machine answers. Check that Tailscale is connected on this iPhone.")
                }
                if !model.machines.isEmpty {
                    HistoryLink(route: .history(nil), title: "history", detail: "energy and usage")
                }
                ForEach(model.machines) { state in
                    NavigationLink(value: Route.detail(state.id)) { MachineCard(state: state) }
                        .buttonStyle(CardButtonStyle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
        }
        .refreshable { await model.refresh() }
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
                Text("Run this on a machine in your tailnet, then copy the line it prints.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                CommandText()
                    .padding(.bottom, 8)
                Button { model.sheet = .settings(.paste) } label: {
                    Label("Paste setup code", systemImage: "doc.on.clipboard").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
                Button { model.sheet = .settings(.scan) } label: {
                    Label("Scan setup code", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.bordered)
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
    }
}

struct MachineCard: View {
    var state: MachineState
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Panel(title: state.machine.name, note: nil, accent: accent, isHeader: false) {
            header
            if typeSize.isAccessibilitySize { hostText.font(.small).lineLimit(2) }
            if state.problem != nil || state.isStale {
                ProblemNote(problem: state.problem, receivedAt: state.sample == nil ? nil : state.receivedAt)
            }
            if let sample = state.sample {
                VStack(alignment: .leading, spacing: 10) {
                    if !sample.warnings.isEmpty { WarningList(warnings: sample.warnings) }
                    figures(sample)
                }
                .compositingGroup()
                .opacity(state.isStale ? 0.5 : 1)
                .saturation(state.isStale ? 0.3 : 1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.machine.name), \(statusText)")
        .accessibilityValue(spokenSummary)
    }

    private var spokenSummary: String {
        var parts: [String] = []
        if let problem = state.problem { parts.append("\(problem.title). \(problem.text)") }
        if let sample = state.sample {
            if state.isStale { parts.append("Old values") }
            parts += sample.warnings.map(\.text)
            parts.append("CPU \(Units.percent(sample.cpu.total).trimmed)")
            parts.append("memory \(Units.percent(sample.mem.usedPercent).trimmed)")
            if let disk = sample.mainDisk { parts.append("disk \(Units.percent(disk.usedPercent).trimmed)") }
            if let battery = sample.battery { parts.append("battery \(Units.percent(battery.percent).trimmed), \(battery.stateText)") }
            parts.append("network down \(Units.rate(sample.netDown).trimmed), up \(Units.rate(sample.netUp).trimmed)")
            parts.append("up \(Units.duration(sample.host.uptime))")
        }
        return parts.joined(separator: ". ")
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
            if !typeSize.isAccessibilitySize { hostText }
            Image(systemName: "chevron.right").foregroundStyle(Theme.dim).accessibilityHidden(true)
        }
        .font(.small)
        .lineLimit(1)
    }

    private var hostText: some View {
        Text(state.sample.map { "\($0.host.osName) · up \(Units.duration($0.host.uptime))" } ?? state.machine.address.text)
            .foregroundStyle(Theme.dim)
            .opacity(state.isStale ? 0.6 : 1)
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
