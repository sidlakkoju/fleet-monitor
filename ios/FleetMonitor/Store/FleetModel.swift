import Foundation
import Observation

@MainActor
@Observable
final class MachineState: Identifiable {
    var machine: Machine
    private(set) var sample: Sample?
    private(set) var live: Sample?
    private(set) var receivedAt: Date?
    private(set) var problem: AgentProblem?
    private(set) var isStale = false
    private(set) var history = History()
    private(set) var processes = ProcessOrder()
    var processKey = ProcessOrder.Key.cpu {
        didSet { sortProcesses() }
    }

    nonisolated let id: Machine.ID

    static let freshFor = 10.0

    init(machine: Machine) {
        self.machine = machine
        id = machine.id
    }

    func receive(_ new: Sample) {
        sample = new
        if new.detail {
            live = new
            sortProcesses()
        }
        history.record(new)
        receivedAt = .now
        problem = nil
        isStale = false
    }

    func fail(_ new: AgentProblem) {
        problem = new
        isStale = sample != nil
    }

    func resume() {
        if let receivedAt, Date.now.timeIntervalSince(receivedAt) > Self.freshFor { isStale = true }
    }

    func forget() {
        sample = nil
        live = nil
        receivedAt = nil
        problem = nil
        isStale = false
        history = History()
        processes = ProcessOrder()
    }

    var isOnline: Bool { sample != nil && problem == nil && !isStale }

    private func sortProcesses() {
        guard let live, let procs = live.procs else { return }
        processes.update(procs.top, by: processKey, at: live.time.timeIntervalSince1970)
    }
}

enum SettingsRoute: Hashable {
    case add, scan
    case edit(Machine.ID)
}

enum FleetSheet: Equatable, Identifiable {
    case settings(SettingsRoute?)
    case link(MachineLink)
    case badLink(String)

    var id: String {
        switch self {
        case .settings: "settings"
        case .link(let link): "link \(link.address.fullText) \(link.name)"
        case .badLink: "bad link"
        }
    }
}

@MainActor
@Observable
final class FleetModel: ActivityDriver {
    private(set) var machines: [MachineState] = []
    private(set) var vaultNotice: String?

    var path: [Machine.ID] = [] {
        didSet { sync() }
    }
    var sheet: FleetSheet? {
        didSet { sync() }
    }
    var sceneIsActive = false {
        didSet {
            if sceneIsActive, !isLoaded { load() }
            sync()
        }
    }

    @ObservationIgnored private let vault: MachineVault
    @ObservationIgnored private lazy var activity = Activity(driver: self)
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var client: AgentClient?
    @ObservationIgnored private var pollers: [SnapshotPoller] = []
    @ObservationIgnored private var stream: LiveStream?

    init(vault: MachineVault) {
        self.vault = vault
        load()
    }

    var screen: Screen {
        if sheet != nil { return .other }
        return path.last.map(Screen.detail) ?? .overview
    }

    var nothingAnswers: Bool {
        !machines.isEmpty && machines.allSatisfy { $0.problem?.isUnreachable == true }
    }

    func state(_ id: Machine.ID) -> MachineState? { machines.first { $0.id == id } }

    private func sync() {
        activity.update(sceneIsActive: sceneIsActive, screen: screen)
    }

    private func load() {
        do {
            machines = try vault.load().map(MachineState.init)
            isLoaded = true
            vaultNotice = nil
        } catch let error as VaultError where error.isLocked {
            vaultNotice = "Unlock the iPhone to read the saved machines."
        } catch {
            isLoaded = true
            vaultNotice = "The saved machines could not be read. Add them again."
        }
    }

    private func save() {
        do {
            try vault.save(machines.map(\.machine))
            vaultNotice = nil
        } catch {
            vaultNotice = "The change could not be saved to the Keychain."
        }
    }

    func put(_ machine: Machine) {
        guard isLoaded else { return }
        if let state = state(machine.id) {
            let moved = state.machine.address != machine.address || state.machine.token != machine.token
            state.machine = machine
            if moved { state.forget() }
        } else {
            machines.append(MachineState(machine: machine))
        }
        save()
        activity.restart()
    }

    func delete(at offsets: IndexSet) {
        let gone = Set(offsets.map { machines[$0].id })
        delete(gone)
    }

    func delete(_ ids: Set<Machine.ID>) {
        machines.removeAll { ids.contains($0.id) }
        path.removeAll { ids.contains($0) }
        save()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        let moving = offsets.map { machines[$0] }
        let index = destination - offsets.count { $0 < destination }
        for offset in offsets.reversed() { machines.remove(at: offset) }
        machines.insert(contentsOf: moving, at: index)
        save()
    }

    func open(_ url: URL) {
        do {
            sheet = .link(try MachineLink(url.absoluteString))
        } catch {
            sheet = .badLink(error.text)
        }
    }

    func existing(for link: MachineLink) -> Machine? {
        machines.first { $0.machine.address == link.address }?.machine
    }

    func accept(_ link: MachineLink) {
        put(Machine(id: existing(for: link)?.id ?? UUID(), name: link.name, address: link.address, token: link.token))
        path = []
        sheet = nil
    }

    func refresh() async {
        await withTaskGroup(of: Void.self) { group in
            for poller in pollers { group.addTask { await poller.refresh() } }
        }
    }

    func startPolling() {
        let client = AgentClient()
        self.client = client
        pollers = machines.map { state in
            state.resume()
            return SnapshotPoller { [weak state] in
                guard let state else { return true }
                do throws(AgentProblem) {
                    let sample = try await client.snapshot(of: state.machine)
                    guard !Task.isCancelled else { return true }
                    state.receive(sample)
                    return true
                } catch {
                    guard !Task.isCancelled else { return true }
                    state.fail(error)
                    return false
                }
            }
        }
        pollers.forEach { $0.start() }
    }

    func stopPolling() {
        pollers.forEach { $0.stop() }
        pollers = []
        client?.close()
        client = nil
    }

    func openStream(_ id: Machine.ID) {
        guard let state = state(id) else { return }
        state.resume()
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2000 : 1000
        let stream = LiveStream(machine: state.machine, interval: interval) { [weak state] event in
            switch event {
            case .sample(let sample): state?.receive(sample)
            case .dropped(let problem): state?.fail(problem)
            }
        }
        self.stream = stream
        stream.open()
    }

    func closeStream() {
        stream?.close()
        stream = nil
    }
}
