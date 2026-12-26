import SwiftUI

struct DetailView: View {
    var state: MachineState

    enum Section: String, CaseIterable, Identifiable {
        case cpu = "CPU", gpu = "GPU", energy = "Energy", memory = "Memory", disk = "Disk", network = "Network"
        case sensors = "Sensors", battery = "Battery", load = "Load over time", processes = "Processes"
        var id: String { rawValue }

        /// Where the Mac puts it when there is room for two columns.
        var column: Int {
            switch self {
            case .cpu, .memory, .load, .processes: 0
            case .gpu, .energy, .disk, .network, .sensors, .battery: 1
            }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    if state.problem != nil || state.isStale {
                        ProblemNote(problem: state.problem, receivedAt: state.sample == nil ? nil : state.receivedAt)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.critical.opacity(state.problem == nil ? 0.05 : 0.12), in: .rect(cornerRadius: 12))
                    }
                    if let sample = state.sample {
                        Group {
                            HostSummary(host: sample.host)
                            #if os(iOS) // the Mac has a switch in the toolbar
                            if sample.energy == nil { HistoryLink(route: .history(state.id), title: "energy", detail: "") }
                            #endif
                            if !sample.warnings.isEmpty { WarningList(warnings: sample.warnings) }
                            #if os(macOS)
                            PanelColumns {
                                ForEach(sections(sample)) { section in
                                    panel(section, sample).id(section).column(section.column)
                                }
                            }
                            #else
                            ForEach(sections(sample)) { section in
                                panel(section, sample).id(section)
                            }
                            #endif
                        }
                        .compositingGroup()
                        .opacity(state.isStale ? 0.5 : 1)
                        .saturation(state.isStale ? 0.3 : 1)
                        if state.machine.isLocal {
                            Text("macOS does not let apps like Fleety read processes, fans or power. To see those and energy, install fleet-agent on this Mac and pair it.")
                                .font(.footnote)
                                .foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if state.isReadDirectly {
                            Text("fleet-agent on this Mac does not answer, so Fleety reads the Mac itself. Processes, fans and power are missing until it is back.")
                                .font(.footnote)
                                .foregroundStyle(Theme.dim)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else if state.problem == nil {
                        ProgressView("Connecting").padding(.top, 80)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            #if os(iOS)
            .toolbar {
                if let sample = state.sample {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Jump to section", systemImage: "list.bullet") {
                            ForEach(sections(sample)) { section in
                                Button(section.rawValue) { proxy.scrollTo(section, anchor: .top) }
                            }
                        }
                    }
                }
            }
            #endif
            #if DEBUG
            .task {
                guard let name = DebugLaunch.current.section, let section = Section(rawValue: name) else { return }
                for _ in 0..<3 {
                    try? await Task.sleep(for: .seconds(1.5))
                    proxy.scrollTo(section, anchor: .top)
                }
            }
            #endif
        }
        .background(Theme.background)
        .navigationTitle(state.machine.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func sections(_ sample: Sample) -> [Section] {
        if state.live == nil, state.problem == nil, !state.isStale { return [.cpu] }
        return Section.allCases.filter { section in
            switch section {
            case .cpu, .memory: true
            case .energy: sample.energy != nil
            case .load: !state.machine.isLocal
            case .gpu: state.live?.gpus.isEmpty == false
            case .disk: !sample.disks.isEmpty || !sample.diskIO.isEmpty
            case .network: !sample.net.isEmpty
            case .sensors: state.live.map { !$0.temps.isEmpty || !$0.fans.isEmpty } ?? false
            case .battery: sample.battery != nil
            case .processes: state.live?.procs != nil
            }
        }
    }

    @ViewBuilder
    private func panel(_ section: Section, _ sample: Sample) -> some View {
        switch section {
        case .cpu: CPUPanel(cpu: sample.cpu, model: sample.host.cpuModel, series: state.history[.cpu])
        case .gpu:
            VStack(spacing: 16) {
                ForEach(Array((state.live?.gpus ?? []).enumerated()), id: \.offset) { index, gpu in
                    GPUPanel(gpu: gpu, series: state.history[.gpu(index)])
                }
            }
        case .energy: if let energy = sample.energy { LiveEnergyPanel(id: state.id, energy: energy, series: state.history[.power]) }
        case .load: LoadHistoryPanel(machine: state.machine)
        case .memory: MemoryPanel(mem: sample.mem, series: state.history[.memory])
        case .disk: DiskPanel(sample: sample, history: state.history)
        case .network: NetworkPanel(sample: sample, history: state.history)
        case .sensors: SensorPanel(temps: state.live?.temps ?? [], fans: state.live?.fans ?? [])
        case .battery: if let battery = sample.battery { BatteryPanel(battery: battery) }
        case .processes: ProcessPanel(state: state)
        }
    }
}

private struct HostSummary: View {
    var host: Sample.Host

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(host.osName) · up \(Units.duration(host.uptime))").foregroundStyle(Theme.text)
            Text("kernel \(host.kernel)" + (host.agent.isEmpty ? "" : " · agent \(host.agent)")).foregroundStyle(Theme.dim)
        }
        .font(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

struct Fact: Identifiable {
    var name: String
    var value: String
    var color = Theme.text
    var id: String { name }
}

struct FactGrid: View {
    var facts: [Fact]
    var minimum = 72.0
    @ScaledMetric(relativeTo: .footnote) private var scale = 1.0

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum * scale), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 8) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 1) {
                    Text(fact.name).font(.small).foregroundStyle(Theme.dim)
                    Text(fact.value).font(.figureBold).foregroundStyle(fact.color)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct CPUPanel: View {
    var cpu: Sample.CPU
    var model: String
    var series: TimeSeries
    @ScaledMetric(relativeTo: .caption) private var cellWidth = 138.0

    var body: some View {
        Panel(title: "cpu", note: model, accent: Theme.cpu) {
            MeterRow(label: "all", percent: cpu.total, detail: "\(cpu.cores.count) cores", spoken: "CPU, all cores")
            LoadGraph(name: "CPU", series: series)
            FactGrid(facts: facts)
            if !cpu.cores.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: cpu.cores.count > 32 ? cellWidth * 0.55 : cellWidth), spacing: 14)], spacing: 5) {
                    ForEach(cpu.cores.indices, id: \.self) { index in
                        HStack(spacing: 6) {
                            Text("\(index)".leftPad(cpu.cores.count > 100 ? 3 : 2)).foregroundStyle(Theme.dim)
                            BlockMeter(percent: cpu.cores[index], height: 8)
                            Text(Units.percent(cpu.cores[index])).foregroundStyle(Theme.text)
                        }
                        .font(.small)
                        .lineLimit(1)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Load per core")
                .accessibilityValue(coreSummary)
            }
        }
    }

    private var facts: [Fact] {
        var facts = zip(["1m", "5m", "15m"], cpu.load).map { Fact(name: "load \($0)", value: Units.load($1).trimmed) }
        if let mhz = cpu.freqMHz { facts.append(Fact(name: "frequency", value: Units.frequency(mhz))) }
        return facts
    }

    private var coreSummary: String {
        guard let busiest = cpu.cores.indices.max(by: { cpu.cores[$0] < cpu.cores[$1] }) else { return "" }
        let busy = cpu.cores.count { $0 >= 50 }
        return "\(cpu.cores.count) cores, \(busy) above 50 percent, busiest is core \(busiest) at \(Units.percent(cpu.cores[busiest]).trimmed)"
    }
}

struct GPUPanel: View {
    var gpu: Sample.GPU
    var series: TimeSeries

    var body: some View {
        Panel(title: "gpu", note: gpu.name, accent: Theme.gpu) {
            MeterRow(label: "util", percent: gpu.util, detail: gpu.clockMHz.map(Units.frequency)?.leftPad(8) ?? "", spoken: "GPU utilisation")
            LoadGraph(name: "GPU", series: series)
            if let used = gpu.memUsed, let total = gpu.memTotal, total > 0 {
                MeterRow(label: "vram", percent: used / total * 100,
                         detail: "\(Units.bytes(used).trimmed) of \(Units.bytes(total).trimmed)".leftPad(20), spoken: "VRAM")
            }
            FactGrid(facts: facts)
        }
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let used = gpu.memUsed, (gpu.memTotal ?? 0) == 0 {
            facts.append(Fact(name: gpu.unified == true ? "shared mem" : "memory", value: Units.bytes(used).trimmed))
        }
        if let c = gpu.tempC { facts.append(Fact(name: "temp", value: Units.celsius(c).trimmed, color: Theme.ramp((c - 40) / 50))) }
        if let watts = gpu.watts {
            facts.append(Fact(name: "power", value: Units.watts(watts).trimmed))
        }
        if let limit = gpu.wattsLimit { facts.append(Fact(name: "limit", value: Units.watts(limit).trimmed)) }
        if let fan = gpu.fanPc { facts.append(Fact(name: "fan", value: Units.percent(fan).trimmed)) }
        return facts
    }
}

struct MemoryPanel: View {
    var mem: Sample.Memory
    var series: TimeSeries

    var body: some View {
        Panel(title: "mem", note: Units.bytes(mem.total).trimmed, accent: Theme.memory) {
            MeterRow(label: "used", percent: mem.usedPercent, detail: Units.bytes(mem.used), spoken: "Memory used")
            LoadGraph(name: "Memory", series: series)
            FactGrid(facts: [
                Fact(name: "available", value: Units.bytes(mem.available).trimmed),
                Fact(name: "cached", value: Units.bytes(mem.cached).trimmed),
            ])
            if mem.swapTotal > 0 {
                MeterRow(label: "swap", percent: mem.swapPercent,
                         detail: "\(Units.bytes(mem.swapUsed).trimmed) of \(Units.bytes(mem.swapTotal).trimmed)".leftPad(20))
            } else {
                Text("no swap").font(.small).foregroundStyle(Theme.dim)
            }
        }
    }
}

struct DiskPanel: View {
    var sample: Sample
    var history: History

    var body: some View {
        Panel(title: "disk", note: nil, accent: Theme.disk) {
            ForEach(sample.disks) { disk in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(disk.mount).font(.figure).foregroundStyle(Theme.text).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Text(disk.fs).font(.small).foregroundStyle(Theme.dim)
                    }
                    .lineLimit(1)
                    .accessibilityHidden(true)
                    MeterRow(label: "used", percent: disk.usedPercent,
                             detail: "\(Units.bytes(disk.free).trimmed) free".leftPad(13), spoken: "Disk \(disk.mount)")
                }
            }
            if !sample.diskIO.isEmpty {
                FlowGraph(up: .init(name: "read ", symbol: "arrow.up", series: history[.diskRead], color: Theme.disk),
                          down: .init(name: "write", symbol: "arrow.down", series: history[.diskWrite], color: Theme.sensors))
                    .padding(.top, 4)
            }
            if sample.diskIO.count > 1 {
                RateTable(titles: ("read", "write"), rows: sample.diskIO.map { .init(name: $0.device, first: $0.read, second: $0.write) })
            }
        }
    }
}

struct NetworkPanel: View {
    var sample: Sample
    var history: History
    @State private var showsVirtual = false

    var body: some View {
        let physical = sample.physicalNet.sorted { ($0.rxTotal + $0.txTotal, $1.name) > ($1.rxTotal + $1.txTotal, $0.name) }
        let virtual = sample.net.filter(\.virtual)
        Panel(title: "net", note: sample.net.contains(where: \.virtual) ? "total excludes virtual" : nil, accent: Theme.network) {
            FlowGraph(up: .init(name: "down", symbol: "arrow.down", series: history[.netDown], color: Theme.network),
                      down: .init(name: "up  ", symbol: "arrow.up", series: history[.netUp], color: Theme.upload))
            RateTable(titles: ("down", "up"), rows: (physical + (showsVirtual ? virtual : [])).map {
                .init(name: $0.name, first: $0.rx, second: $0.tx, isDim: $0.virtual,
                      note: "\(Units.bytes($0.rxTotal).trimmed) down, \(Units.bytes($0.txTotal).trimmed) up since boot" + ($0.virtual ? ", virtual" : ""))
            })
            if !virtual.isEmpty {
                Button(showsVirtual ? "Hide virtual" : "Show \(virtual.count) virtual") { showsVirtual.toggle() }
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: Metrics.target)
            }
        }
    }
}

struct RateTable: View {
    struct Row: Identifiable {
        var name: String
        var first: Double
        var second: Double
        var isDim = false
        var note: String?
        var id: String { name }
    }

    var titles: (String, String)
    var rows: [Row]
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    Spacer()
                    Text(titles.0.leftPad(4).rightPad(10))
                    Text(titles.1.leftPad(4).rightPad(10))
                }
                .font(.figure)
                .foregroundStyle(Theme.dim)
                .accessibilityHidden(true)
            }
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 1) {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Text(row.name).foregroundStyle(row.isDim ? Theme.dim : Theme.text)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Units.rate(row.first))
                        Text(Units.rate(row.second))
                    }
                    .font(.figure)
                    .foregroundStyle(row.isDim ? Theme.dim : Theme.text)
                    .lineLimit(1)
                    if let note = row.note { Text(note).font(.small).foregroundStyle(Theme.dim) }
                }
                .accessibilityElement()
                .accessibilityLabel(row.name)
                .accessibilityValue("\(titles.0) \(Units.rate(row.first).trimmed), \(titles.1) \(Units.rate(row.second).trimmed). \(row.note ?? "")")
            }
        }
    }
}

struct SensorPanel: View {
    var temps: [Sample.Temperature]
    var fans: [Sample.Fan]

    var body: some View {
        Panel(title: "sensors", note: nil, accent: Theme.sensors) {
            ForEach(Array(temps.enumerated()), id: \.offset) { _, temp in
                HStack(spacing: 8) {
                    Text(temp.label).foregroundStyle(Theme.text).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    BlockMeter(percent: temp.c).frame(width: 82)
                    Text(Units.celsius(temp.c))
                }
                .accessibilityElement()
                .accessibilityLabel(temp.label)
                .accessibilityValue("\(Units.fixed(temp.c, 0)) degrees Celsius")
            }
            if !temps.isEmpty, !fans.isEmpty { Rectangle().fill(Theme.unlit).frame(height: 1) }
            ForEach(Array(fans.enumerated()), id: \.offset) { _, fan in
                HStack(spacing: 8) {
                    Image(systemName: "fan").foregroundStyle(Theme.dim).accessibilityHidden(true)
                    Text(fan.label).frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(Units.fixed(fan.rpm, 0).leftPad(5)) rpm")
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.figure)
        .foregroundStyle(Theme.text)
        .lineLimit(1)
    }
}

struct BatteryPanel: View {
    var battery: Sample.Battery

    var body: some View {
        Panel(title: "battery", note: battery.stateText, accent: Theme.battery) {
            MeterRow(label: "now", percent: battery.percent, detail: "", spoken: "Battery, \(battery.stateText)", color: batteryColor(battery))
            if !facts.isEmpty { FactGrid(facts: facts) }
        }
    }

    private var facts: [Fact] {
        var facts: [Fact] = []
        if let minutes = battery.minutes {
            facts.append(Fact(name: battery.isDischarging ? "time left" : "until full", value: Units.duration(minutes * 60)))
        }
        if let watts = battery.watts, abs(watts) >= 0.05 { facts.append(Fact(name: watts < 0 ? "charging at" : "power", value: Units.watts(abs(watts)).trimmed)) }
        if let health = battery.healthPc { facts.append(Fact(name: "health", value: Units.percent(health).trimmed)) }
        if let cycles = battery.cycles { facts.append(Fact(name: "cycles", value: "\(cycles)")) }
        return facts
    }
}

struct ProcessPanel: View {
    var state: MachineState
    @State private var filter = ""
    @State private var showsAll = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let short = 20

    var body: some View {
        let rows = state.processes.filtered(filter)
        let shown = showsAll ? rows : Array(rows.prefix(Self.short))
        Panel(title: "proc", note: state.live?.procs.map { "\($0.total) processes" }, accent: Theme.processes) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.dim).accessibilityHidden(true)
                    TextField("Filter by name", text: $filter)
                        .textFieldStyle(.plain)
                        .literalInput()
                        .submitLabel(.done)
                    if !filter.isEmpty {
                        Button("Clear filter", systemImage: "xmark.circle.fill") { filter = "" }
                            .labelStyle(.iconOnly)
                            .foregroundStyle(Theme.dim)
                            .frame(width: 32, height: Metrics.target)
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: Metrics.target)
                .background(Theme.unlit, in: .rect(cornerRadius: 8))
                sortButton("cpu", .cpu)
                sortButton("mem", .memory)
            }
            .font(.figure)
            if rows.isEmpty {
                Text(filter.isEmpty ? "No processes reported." : "No match among the busiest processes.")
                    .font(.footnote)
                    .foregroundStyle(Theme.dim)
            }
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(shown) { row($0) }
            }
            .transaction { $0.animation = nil }
            if rows.count > Self.short {
                Button(showsAll ? "Show fewer" : "Show all \(rows.count)") { showsAll.toggle() }
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: Metrics.target)
            }
        }
    }

    private func sortButton(_ title: String, _ key: ProcessOrder.Key) -> some View {
        let isOn = state.processKey == key
        return Button { state.processKey = key } label: {
            Text(title)
                .font(isOn ? .figureBold : .figure)
                .foregroundStyle(isOn ? Color.black : Theme.text)
                .frame(minWidth: 48, minHeight: Metrics.target)
                .background(isOn ? Theme.processes : Theme.unlit, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key == .cpu ? "Sort by CPU" : "Sort by memory")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func row(_ process: Sample.Process) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            (Text(process.name).foregroundStyle(Theme.text) + Text("  \(String(process.pid)) \(process.user)").foregroundStyle(Theme.dim).font(.small))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Text(Units.processCPU(process.cpu) + "%")
                    .foregroundStyle(process.cpu >= 1 ? Theme.ramp(process.cpu / 200) : Theme.dim)
                Text(Units.bytes(process.mem)).foregroundStyle(state.processKey == .memory ? Theme.text : Theme.dim)
            }
        }
        .font(.figure)
        .lineLimit(1)
        .accessibilityElement()
        .accessibilityLabel(process.name)
        .accessibilityValue("CPU \(Units.fixed(process.cpu, 1)) percent, memory \(Units.bytes(process.mem).trimmed), user \(process.user), process \(process.pid)")
    }
}
