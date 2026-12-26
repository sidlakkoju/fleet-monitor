import SwiftUI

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
        .accessibilityLabel("\(state.machine.name), \(state.statusText)")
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
            if let energy = sample.energy { parts.append("power \(Units.watts(energy.watts).trimmed), \(Units.energy(energy.todayWh)) today") }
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
            StatusDot(state: state)
            Text(state.statusText).foregroundStyle(Theme.text)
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
        if let energy = sample.energy { EnergyRow(energy: energy) }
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

struct StatusDot: View {
    var state: MachineState

    var body: some View {
        Circle()
            .fill(state.isOnline ? Theme.good : state.problem == nil ? Theme.dim : Theme.critical)
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

extension MachineState {
    var statusText: String {
        if isOnline { return "online" }
        switch problem {
        case .unreachable, .blocked: return "offline"
        case .badToken, .agent: return "error"
        case nil: return sample == nil ? "connecting" : "stale"
        }
    }
}

struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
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
