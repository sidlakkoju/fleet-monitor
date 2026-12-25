import SwiftUI

/// Energy and usage over time, for one machine or, without an id, for all.
struct HistoryView: View {
    var machineID: Machine.ID?

    @Environment(FleetModel.self) private var model
    @AppStorage("historyRange") private var range = HistoryRange.day
    @AppStorage(Electricity.key) private var price = Electricity.usual
    @State private var store = HistoryStore()

    private struct Refresh: Equatable {
        var machine: Machine.ID?
        var range: HistoryRange
        var isActive: Bool
    }

    private struct Entry: Identifiable {
        var state: MachineState
        var color: Color
        var history: EnergyHistory
        var id: Machine.ID { state.id }
        @MainActor var name: String { state.machine.name }
    }

    private var states: [MachineState] {
        guard let machineID else { return model.machines }
        return model.state(machineID).map { [$0] } ?? []
    }

    private var entries: [Entry] {
        states.enumerated().compactMap { index, state in
            store.history(state.id, range).map { Entry(state: state, color: Theme.machine(index), history: $0) }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Range", selection: $range) {
                        ForEach(HistoryRange.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    problems
                    let entries = entries
                    if entries.isEmpty {
                        if !states.contains(where: { store.problem($0.id, range) != nil }) { ProgressView("Loading").padding(.top, 80) }
                    } else if entries.allSatisfy({ $0.history.total == nil }) {
                        ContentUnavailableView("Nothing logged yet", systemImage: "clock",
                                               description: Text("The agent takes a reading every 15 seconds. Come back in a minute."))
                    } else if machineID != nil, let entry = entries.first {
                        PanelColumns { single(entry.history) }
                    } else {
                        PanelColumns { combined(entries) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .refreshable { await load() }
            #if DEBUG
            .task {
                guard let name = DebugLaunch.current.section else { return }
                try? await Task.sleep(for: .seconds(3))
                proxy.scrollTo(name, anchor: .top)
            }
            #endif
        }
        .background(Theme.background)
        .navigationTitle(states.first.map { machineID == nil ? "All devices" : $0.machine.name } ?? "History")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .task(id: Refresh(machine: machineID, range: range, isActive: model.historyMayLoad)) {
            guard model.historyMayLoad else { return }
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func load() async { await store.load(states.map(\.machine), range) }

    @ViewBuilder
    private var problems: some View {
        ForEach(states) { state in
            if let problem = store.problem(state.id, range) {
                Banner(icon: "exclamationmark.triangle",
                       text: "\(machineID == nil ? state.machine.name + ": " : "")\(problem.title). \(problem.text)"
                           + (store.history(state.id, range) != nil ? " Showing what was loaded before."
                               : machineID == nil ? " It is missing from the totals." : ""))
            }
        }
    }

    // MARK: One machine

    @ViewBuilder
    private func single(_ history: EnergyHistory) -> some View {
        let total = history.total
        SummaryPanel(wh: total?.power == nil ? nil : total?.wh, price: price, range: range, facts: facts(history))
            .id("Summary").column(0)
        if total?.power != nil {
            EnergyPanel(tracks: history.parts.map { part in
                HistoryTrack(id: part.id, name: part.name, isEstimate: !part.measured, buckets: history.bars) { $0.power?.wh[part.id] }
            }, color: Theme.part, range: range, span: history.span, price: price)
            .id("Energy").column(0)
            LinePanel(title: "power", accent: Theme.sensors, tracks: [HistoryTrack(id: "power", name: "Power", buckets: history.series) { $0.power?.watts }],
                      color: { _ in Theme.partSystem }, range: range, span: history.span, fills: true,
                      average: { _ in total?.power?.watts }, format: { Units.watts($0).trimmed })
                .id("Power").column(1)
        } else {
            Banner(icon: "bolt.slash", text: "This machine reports no power readings, so only its usage is logged.")
        }
        LinePanel(title: "usage", accent: Theme.cpu, tracks: usage(history), color: Theme.part, range: range, span: history.span, ceiling: 100,
                  average: { id in id == "cpu" ? total?.cpu : id == "gpu" ? total?.gpu : total?.mem },
                  format: { Units.percent($0).trimmed })
            .id("Usage").column(1)
        if let battery = total?.battery { batteryPanel(battery, total?.secs ?? 0).column(1) }
        if total?.power != nil { SourcePanel(parts: history.parts).id("Sources").column(0) }
        logNote(history.since)
    }

    private func usage(_ history: EnergyHistory) -> [HistoryTrack] {
        [HistoryTrack(id: "cpu", name: "CPU", buckets: history.series) { $0.cpu },
         HistoryTrack(id: "gpu", name: "GPU", buckets: history.series) { $0.gpu },
         HistoryTrack(id: "memory", name: "Memory", buckets: history.series) { $0.mem }].filter { !$0.points.isEmpty }
    }

    private func facts(_ history: EnergyHistory) -> [Fact] {
        var facts: [Fact] = []
        if let now = history.now { facts.append(Fact(name: "now", value: Units.watts(now.watts).trimmed)) }
        if let power = history.total?.power {
            facts.append(Fact(name: "average", value: Units.watts(power.watts).trimmed))
            facts.append(Fact(name: "peak", value: Units.watts(power.peak).trimmed))
        }
        if let monthly = history.monthlyWh(at: .now) {
            facts.append(Fact(name: "per month", value: Units.money(monthly / 1000 * price)))
        }
        if let state = history.now?.stateText { facts.append(Fact(name: "power", value: state)) }
        return facts
    }

    private func batteryPanel(_ battery: EnergyHistory.Battery, _ secs: Double) -> some View {
        Panel(title: "battery", note: range.caption, accent: Theme.battery) {
            FactGrid(facts: [
                Fact(name: "on battery", value: Units.duration(battery.secs)),
                Fact(name: "energy", value: Units.energy(battery.wh)),
                Fact(name: "charging", value: Units.duration(battery.chargeSecs)),
                Fact(name: "awake", value: Units.duration(secs)),
            ])
        }
    }

    // MARK: All machines

    @ViewBuilder
    private func combined(_ entries: [Entry]) -> some View {
        let powered = entries.filter { $0.history.total?.power != nil }
        let span = powered.first?.history.span ?? entries[0].history.span
        let colors = Dictionary(uniqueKeysWithValues: entries.map { ($0.id.uuidString, $0.color) })
        let color = { (id: String) in colors[id] ?? Theme.dim }
        SummaryPanel(wh: powered.isEmpty ? nil : powered.reduce(0) { $0 + ($1.history.total?.wh ?? 0) }, price: price, range: range, facts: facts(entries))
            .id("Summary").column(0)
        if !powered.isEmpty {
            EnergyPanel(tracks: powered.map { entry in
                HistoryTrack(id: entry.id.uuidString, name: entry.name, buckets: entry.history.bars) { $0.power == nil ? nil : $0.wh }
            }, color: color, range: range, span: span, price: price)
            .id("Energy").column(0)
            LinePanel(title: "power", accent: Theme.sensors, tracks: powered.map { entry in
                HistoryTrack(id: entry.id.uuidString, name: entry.name, buckets: entry.history.series) { $0.power?.watts }
            }, color: color, range: range, span: span,
                      average: { id in entries.first { $0.id.uuidString == id }?.history.total?.power?.watts }, format: { Units.watts($0).trimmed })
                .id("Power").column(1)
        }
        LinePanel(title: "cpu", accent: Theme.cpu, tracks: entries.map { entry in
            HistoryTrack(id: entry.id.uuidString, name: entry.name, buckets: entry.history.series) { $0.cpu }
        }, color: color, range: range, span: span, ceiling: 100,
                  average: { id in entries.first { $0.id.uuidString == id }?.history.total?.cpu }, format: { Units.percent($0).trimmed })
            .id("Usage").column(1)
        ForEach(entries) { entry in
            HistoryLink(route: .history(entry.id), title: entry.name, detail: entry.history.total.map { total in
                total.power == nil ? "no power readings" : "\(Units.energy(total.wh)) · \(Units.money(total.wh / 1000 * price))"
            } ?? "nothing logged")
        }
        Text("Totals include estimates. Open a device to see what is measured.")
            .font(.footnote).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
        logNote(entries.compactMap(\.history.since).min())
    }

    private func facts(_ entries: [Entry]) -> [Fact] {
        var facts: [Fact] = []
        let now = entries.compactMap(\.history.now?.watts)
        if !now.isEmpty { facts.append(Fact(name: "now", value: Units.watts(now.reduce(0, +)).trimmed)) }
        let monthly = entries.compactMap { $0.history.monthlyWh(at: .now) }
        if !monthly.isEmpty { facts.append(Fact(name: "per month", value: Units.money(monthly.reduce(0, +) / 1000 * price))) }
        facts.append(Fact(name: "devices", value: "\(entries.count) of \(states.count)"))
        return facts
    }

    @ViewBuilder
    private func logNote(_ since: Double?) -> some View {
        if let since {
            Text("Logging since \(Date(timeIntervalSince1970: since).formatted(date: .abbreviated, time: .shortened)).")
                .font(.footnote).foregroundStyle(Theme.dim).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct HistoryLink: View {
    var route: Route
    var title: String
    var detail: String
    #if os(macOS)
    @Environment(FleetModel.self) private var model
    #endif

    var body: some View {
        #if os(macOS)
        Button { model.path = [route] } label: { label }.buttonStyle(.plain)
        #else
        NavigationLink(value: route) { label }.buttonStyle(.plain)
        #endif
    }

    private var label: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill").foregroundStyle(Theme.battery).accessibilityHidden(true)
            Text(title).font(.panelTitle).foregroundStyle(Theme.text)
            Spacer(minLength: 8)
            Text(detail).font(.small).foregroundStyle(Theme.dim).multilineTextAlignment(.trailing)
            Image(systemName: "chevron.right").font(.small).foregroundStyle(Theme.dim).accessibilityHidden(true)
        }
        .padding(14)
        .contentShape(.rect)
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.battery.opacity(0.45), lineWidth: 1) }
    }
}

private struct SummaryPanel: View {
    var wh: Double?
    var price: Double
    var range: HistoryRange
    var facts: [Fact]
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    @AppStorage(SettingsTab.key) private var tab = SettingsTab.general
    #else
    @Environment(FleetModel.self) private var model
    #endif

    private var priceLabel: some View {
        Label("$\(price.formatted(.number.precision(.fractionLength(2...4)))) per kWh", systemImage: "pencil").font(.small)
    }

    var body: some View {
        Panel(title: "total", note: range.caption, accent: Theme.battery) {
            if let wh {
                HStack(alignment: .firstTextBaseline) {
                    Text(Units.energy(wh)).font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    Text(Units.money(wh / 1000 * price)).font(.system(.title, design: .rounded, weight: .semibold)).foregroundStyle(Theme.battery)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityElement(children: .combine)
            }
            FactGrid(facts: facts)
            if wh != nil {
                Group {
                    #if os(macOS)
                    Button {
                        tab = .general
                        openSettings()
                    } label: { priceLabel }.buttonStyle(.link)
                    #else
                    Button { model.sheet = .settings(nil) } label: { priceLabel }
                    #endif
                }
                .accessibilityHint("Opens Settings to change the price")
            }
        }
    }
}

private struct SourcePanel: View {
    var parts: [EnergyHistory.Part]

    var body: some View {
        Panel(title: "where the numbers come from", note: nil, accent: Theme.dim) {
            ForEach(parts) { part in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(part.name).foregroundStyle(Theme.text)
                        Spacer(minLength: 8)
                        Label(part.measured ? "measured" : "estimated", systemImage: part.measured ? "checkmark.seal" : "questionmark.circle")
                            .foregroundStyle(part.measured ? Theme.good : Theme.caution)
                    }
                    .font(.figure)
                    Text(part.source).font(.footnote).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
