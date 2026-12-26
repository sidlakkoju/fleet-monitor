import SwiftUI

struct EnergyRow: View {
    var energy: Sample.Energy
    @AppStorage(Electricity.key) private var price = Electricity.usual
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 8) {
                Text("power").foregroundStyle(Theme.dim)
                Text(Units.watts(energy.watts)).foregroundStyle(Theme.battery)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 6) {
                Text("today").foregroundStyle(Theme.dim)
                Text("\(Units.energy(energy.todayWh)) · \(Units.money(energy.todayWh / 1000 * price))").foregroundStyle(Theme.text)
            }
        }
        .font(.figure)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }
}

struct LiveEnergyPanel: View {
    var id: Machine.ID
    var energy: Sample.Energy
    var series: TimeSeries
    @AppStorage(Electricity.key) private var price = Electricity.usual
    @ScaledMetric(relativeTo: .footnote) private var height = 60.0
    #if os(macOS)
    @Environment(FleetModel.self) private var model
    #endif

    var body: some View {
        Panel(title: "energy", note: "watts, last 2 minutes", accent: Theme.battery) {
            DotGraph(series: series, ceiling: Self.ceiling(series.peak), tint: .accent(Theme.battery))
                .frame(height: height)
                .accessibilityElement()
                .accessibilityLabel("Power graph, last 2 minutes")
                .accessibilityValue("now \(Units.watts(energy.watts).trimmed), peak \(Units.watts(series.peak).trimmed)")
            FactGrid(facts: [
                Fact(name: "now", value: Units.watts(energy.watts).trimmed),
                Fact(name: "today", value: Units.energy(energy.todayWh)),
                Fact(name: "cost today", value: Units.money(energy.todayWh / 1000 * price)),
            ])
            Group {
                #if os(macOS)
                Button { model.showsEnergy = true } label: { label }.buttonStyle(.link)
                #else
                NavigationLink(value: Route.history(id)) { label }
                #endif
            }
            .frame(maxWidth: .infinity, minHeight: Metrics.target)
        }
    }

    private var label: some View { Label("Open Energy", systemImage: "bolt.fill").font(.footnote.weight(.medium)) }

    static func ceiling(_ peak: Double) -> Double {
        var top = 15.0
        while top < peak { top *= 2 }
        return top
    }
}

struct LoadHistoryPanel: View {
    var machine: Machine
    @Environment(FleetModel.self) private var model
    @AppStorage("loadRange") private var range = HistoryRange.day
    @State private var store = HistoryStore()
    @State private var selected: Date?

    private struct Refresh: Equatable {
        var machine: Machine
        var range: HistoryRange
        var isActive: Bool
    }

    var body: some View {
        let history = store.history(machine.id, range)
        let tracks = history.map(tracks) ?? []
        Panel(title: "load over time", note: selected.flatMap { LineChart.pick(tracks, $0) }.map { range.label($0.start, fine: true) } ?? "average", accent: Theme.cpu) {
            Picker("Range", selection: $range) {
                ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if let history, !tracks.isEmpty {
                LineChart(tracks: tracks, color: Theme.part, range: range, span: history.span, ceiling: 100,
                          average: { id in id == "cpu" ? history.total?.cpu : id == "gpu" ? history.total?.gpu : history.total?.mem },
                          format: { Units.percent($0).trimmed }, axis: Units.axisPercent, selected: $selected)
            } else {
                Text(history != nil ? "Nothing logged yet." : store.problem(machine.id, range).map { "\($0.title). \($0.text)" } ?? "Loading")
                    .font(.footnote).foregroundStyle(Theme.dim)
            }
        }
        .task(id: Refresh(machine: machine, range: range, isActive: model.historyMayLoad)) {
            guard model.historyMayLoad else { return }
            while !Task.isCancelled {
                await store.load([machine], range)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func tracks(_ history: EnergyHistory) -> [HistoryTrack] {
        [HistoryTrack(id: "cpu", name: "CPU", buckets: history.series) { $0.cpu },
         HistoryTrack(id: "gpu", name: "GPU", buckets: history.series) { $0.gpu },
         HistoryTrack(id: "memory", name: "Memory", buckets: history.series) { $0.mem }].filter { !$0.points.isEmpty }
    }
}
