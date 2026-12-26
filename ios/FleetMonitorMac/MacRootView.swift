import SwiftUI

/// What the sidebar selects.
enum Place: Hashable {
    case all, ai
    case machine(Machine.ID)
}

extension FleetModel {
    var place: Place {
        get { path.last == .ai ? .ai : path.last?.machine.map(Place.machine) ?? .all }
        set { go(to: newValue, energy: showsEnergy) }
    }

    var showsEnergy: Bool {
        get { if case .history = path.last { true } else { false } }
        set { go(to: place == .ai ? .all : place, energy: newValue) }
    }

    private func go(to place: Place, energy: Bool) {
        let hasEnergy = place == .machine(Machine.localID) ? false : !machines.isEmpty
        let next: [Route] = switch (place, energy && hasEnergy) {
        case (.all, false): []
        case (.all, true): [.history(nil)]
        case (.ai, _): [.ai]
        case (.machine(let id), false): [.detail(id)]
        case (.machine(let id), true): [.history(id)]
        }
        if next != path { path = next }
    }
}

struct MacRootView: View {
    var inbox: ShareInbox?

    @Environment(FleetModel.self) private var model
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 210, ideal: 260, max: 340)
        } detail: {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.background)
                .toolbar {
                    if !model.machines.isEmpty, model.place != .ai, model.place != .machine(Machine.localID) {
                        ToolbarItem(placement: .primaryAction) {
                            Picker("View", selection: $model.showsEnergy) {
                                Text("Performance").tag(false)
                                Text("Energy").tag(true)
                            }
                            .pickerStyle(.segmented)
                        }
                    }
                }
        }
        .background(VisibilityReader { model.sceneIsActive = $0 })
        .sheet(item: $model.sheet) { sheet in
            switch sheet {
            case .settings(.add): MachineForm(machine: nil).dialog(height: 345)
            case .settings(.edit(let id)): MachineForm(machine: model.state(id)?.machine).dialog(height: 395)
            case .settings(.share(let id)):
                if let machine = model.state(id)?.machine {
                    ShareView(machine: machine).dialog(height: model.shareTargets(for: machine).isEmpty ? 240 : 380)
                }
            case .settings: MacPasteView()
            case .link(let link): LinkConfirmView(link: link)
            case .pair(let pairing): PairConfirmView(pairing: pairing)
            case .badLink(let text): BadLinkView(text: text)
            case .setup: SetupView()
            }
        }
        .onOpenURL { model.open($0) }
        .task(id: model.sceneIsActive) {
            if model.sceneIsActive, let inbox { await model.watch(inbox) }
        }
        #if DEBUG
        .task {
            guard DebugLaunch.current.route == "settings" else { return }
            model.sheet = nil
            openSettings()
        }
        #endif
    }

    @ViewBuilder
    private var page: some View {
        switch model.path.last {
        case .detail(let id): if let state = model.state(id) { DetailView(state: state).id(id) }
        case .history(let id): HistoryView(machineID: id)
        case .ai: AIUsageView()
        case nil: MacOverview()
        }
    }
}

private struct Sidebar: View {
    @Environment(FleetModel.self) private var model
    @State private var removing: Machine?

    var body: some View {
        List(selection: Binding<Place?>(get: { model.place }, set: { if let place = $0 { model.place = place } })) {
            Label("All devices", systemImage: "square.grid.2x2").tag(Place.all)
            if !model.aiAccounts.isEmpty || model.place == .ai {
                Label("AI usage", systemImage: "sparkles").tag(Place.ai)
            }
            if !model.devices.isEmpty {
                Section("Devices") {
                    if model.showsLocal, let local = model.local {
                        SidebarRow(state: local).tag(Place.machine(local.id))
                    }
                    ForEach(model.machines) { state in
                        SidebarRow(state: state)
                            .tag(Place.machine(state.id))
                            .contextMenu {
                                Button("Share…") { model.sheet = .settings(.share(state.id)) }
                                Button("Edit…") { model.sheet = .settings(.edit(state.id)) }
                                Button("Remove…", role: .destructive) { removing = state.machine }
                            }
                    }
                    .onMove { model.move(from: $0, to: $1) }
                }
            }
        }
        .loadsAIUsage(while: model.sceneIsActive)
        .safeAreaInset(edge: .bottom) {
            Menu {
                Button("Paste Setup Code…") { model.sheet = .settings(.paste) }
                Button("Add by Hand…") { model.sheet = .settings(.add) }
            } label: {
                Label("Add device", systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { machine in
            Button("Remove", role: .destructive) { model.delete([machine.id]) }
        } message: { _ in
            Text("Its address and token are removed from this Mac.")
        }
    }
}

private struct SidebarRow: View {
    var state: MachineState

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(state: state)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.machine.name).lineLimit(1)
                Text(summary).font(.small).opacity(0.7).lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if state.isOnline, let warning = state.sample?.warnings.first {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.color(warning.level))
                    .help(warning.text)
                    .accessibilityLabel(warning.text)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private var summary: String {
        guard state.isOnline, let sample = state.sample else { return state.statusText }
        let parts = ["cpu \(Units.percent(sample.cpu.total).trimmed)", "mem \(Units.percent(sample.mem.usedPercent).trimmed)",
                     sample.energy.map { "\(Units.fixed($0.watts, 0)) W" }]
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}

private struct MacOverview: View {
    @Environment(FleetModel.self) private var model

    var body: some View {
        Group {
            if model.devices.isEmpty, model.vaultNotice == nil { EmptyFleet() } else { cards }
        }
        .navigationTitle("All devices")
    }

    private var cards: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let notice = model.vaultNotice {
                    Banner(icon: "lock", text: notice)
                }
                if model.nothingAnswers {
                    Banner(icon: "network.slash", text: "No machine answers. Check that Tailscale is connected on this Mac.")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 350), spacing: 16, alignment: .top)], spacing: 16) {
                    AIUsageCard()
                    ForEach(model.devices) { state in
                        Button { model.place = .machine(state.id) } label: { MachineCard(state: state) }
                            .buttonStyle(CardButtonStyle())
                    }
                }
            }
            .padding(16)
        }
    }
}
