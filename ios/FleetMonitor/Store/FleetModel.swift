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
    private(set) var isReadDirectly = false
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

    func receive(_ new: Sample, directly: Bool = false) {
        sample = new
        isReadDirectly = directly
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
        isReadDirectly = false
        history = History()
        processes = ProcessOrder()
    }

    var isOnline: Bool { sample != nil && problem == nil && !isStale }

    private func sortProcesses() {
        guard let live, let procs = live.procs else { return }
        processes.update(procs.top, by: processKey, at: live.time.timeIntervalSince1970)
    }
}

enum Route: Hashable {
    case detail(Machine.ID)
    case history(Machine.ID?) // nil for all machines
    case ai

    var machine: Machine.ID? {
        switch self {
        case .detail(let id): id
        case .history(let id): id
        case .ai: nil
        }
    }
}

enum SettingsRoute: Hashable {
    case add, scan, paste
    case edit(Machine.ID)
    case share(Machine.ID)
}

enum FleetSheet: Identifiable {
    case settings(SettingsRoute?)
    case link(MachineLink)
    case pair(Pairing)
    case badLink(String)
    #if os(macOS)
    case setup
    #endif

    var id: String {
        switch self {
        case .settings: "settings"
        case .link(let link): "link \(link.address.fullText) \(link.name)"
        case .pair(let pairing): "pair \(pairing.id)"
        case .badLink: "bad link"
        #if os(macOS)
        case .setup: "setup"
        #endif
        }
    }
}

@MainActor
@Observable
final class FleetModel: ActivityDriver {
    private(set) var machines: [MachineState] = []
    private(set) var local: MachineState?
    private(set) var showsLocal = false
    private(set) var vaultNotice: String?
    private(set) var reloads = 0
    let ai = AIUsageStore()

    var path: [Route] = [] {
        didSet { sync() }
    }
    var sheet: FleetSheet? {
        didSet {
            if case .pair(let pairing) = oldValue, sheet?.id != oldValue?.id { pairing.cancel() }
            sync()
        }
    }
    /// On the iPhone, whether the app is in front. On the Mac, whether any part of its window can be seen.
    var sceneIsActive = false {
        didSet { wake(sceneIsActive) }
    }
    /// The Mac's menu bar panel.
    var menuIsOpen = false {
        didSet { wake(menuIsOpen) }
    }

    @ObservationIgnored private let vault: MachineVault
    @ObservationIgnored private let localSource: LocalSource?
    @ObservationIgnored private var localStream: SnapshotPoller?
    @ObservationIgnored private lazy var activity = Activity(driver: self)
    @ObservationIgnored private var ownHosts: Set<String> = []
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var client: AgentClient?
    @ObservationIgnored private var pollers: [SnapshotPoller] = []
    @ObservationIgnored private var stream: LiveStream?
    @ObservationIgnored private var streamed: Machine.ID?

    @ObservationIgnored private let exchange: Pairing.Exchange
    @ObservationIgnored private let showsSidebar: Bool

    init(vault: MachineVault, showsSidebar: Bool = false, localSource: LocalSource? = nil,
         exchange: @escaping Pairing.Exchange = PairingClient.exchange) {
        self.vault = vault
        self.localSource = localSource
        self.exchange = exchange
        self.showsSidebar = showsSidebar
        if let localSource, let address = try? MachineAddress(host: "localhost") {
            local = MachineState(machine: Machine(id: Machine.localID, name: localSource.name, address: address, token: ""))
        }
        load()
        updateLocal()
    }

    var screen: Screen {
        if sheet != nil { return .other }
        switch path.last {
        case .detail(let id): return .detail(id)
        case .history, .ai: return .other // they load their own data, once a minute
        case nil: return .overview
        }
    }

    var nothingAnswers: Bool {
        !machines.isEmpty && machines.allSatisfy { $0.problem?.isUnreachable == true }
    }

    var devices: [MachineState] { (showsLocal ? [local].compactMap(\.self) : []) + machines }

    func state(_ id: Machine.ID) -> MachineState? {
        id == Machine.localID ? local : machines.first { $0.id == id }
    }

    func reload() { reloads += 1 }

    var hasOwnMachine: Bool {
        updateLocal()
        return !showsLocal
    }

    func addOwnMachine(_ text: String) async -> Bool {
        guard let link = try? PairingLink(text), isReady(), let reply = try? await exchange(link) else { return false }
        return store(link, with: reply)
    }

    private func updateLocal() {
        guard let localSource, local != nil else { return }
        ownHosts = localSource.hosts()
        let shows = !machines.contains { isOwn($0.machine) }
        if shows != showsLocal { showsLocal = shows }
    }

    private func isOwn(_ machine: Machine) -> Bool { machine.address.isOne(of: ownHosts) }

    private func ownSample(_ state: MachineState, after problem: AgentProblem, detail: Bool) async -> Sample? {
        guard problem != .badToken, let localSource, isOwn(state.machine) else { return nil }
        return try? await localSource.sample(detail: detail)
    }

    /// The history loads while its screen can be seen. A sheet covers it on the iPhone, not on the Mac.
    var historyMayLoad: Bool { sceneIsActive && (showsSidebar || sheet == nil) }

    private func wake(_ isVisible: Bool) {
        if isVisible, !isLoaded { load() }
        sync()
    }

    private func sync() {
        activity.update(sceneIsActive: sceneIsActive || menuIsOpen, screen: sceneIsActive ? screen : .overview, keepsPolling: showsSidebar)
    }

    private func load() {
        do {
            machines = try vault.load().map(MachineState.init)
            isLoaded = true
            vaultNotice = nil
        } catch let error as VaultError where error.isLocked {
            vaultNotice = "Unlock the \(Device.name) to read the saved machines."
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

    @discardableResult
    func put(_ machine: Machine) -> Bool {
        guard isLoaded else { return false }
        var list = machines.map(\.machine)
        if let index = list.firstIndex(where: { $0.id == machine.id }) { list[index] = machine } else { list.append(machine) }
        do {
            try vault.save(list)
            vaultNotice = nil
        } catch {
            vaultNotice = "The change could not be saved to the Keychain."
            return false
        }
        if let state = state(machine.id) {
            let moved = state.machine.address != machine.address || state.machine.token != machine.token
            state.machine = machine
            if moved { state.forget() }
        } else {
            machines.append(MachineState(machine: machine))
        }
        updateLocal()
        activity.restart()
        return true
    }

    func delete(at offsets: IndexSet) {
        let gone = Set(offsets.map { machines[$0].id })
        delete(gone)
    }

    func delete(_ ids: Set<Machine.ID>) {
        machines.removeAll { ids.contains($0.id) }
        path.removeAll { $0.machine.map(ids.contains) ?? false }
        save()
        updateLocal()
        activity.restart()
    }

    func move(from offsets: IndexSet, to destination: Int) {
        let moving = offsets.map { machines[$0] }
        let index = destination - offsets.count { $0 < destination }
        for offset in offsets.reversed() { machines.remove(at: offset) }
        machines.insert(contentsOf: moving, at: index)
        save()
    }

    func open(_ url: URL) {
        if case .pair(let pairing) = sheet, pairing.phase == .working { return }
        do {
            try open(text: url.absoluteString)
        } catch {
            sheet = .badLink(error.text)
        }
    }

    func open(text: String) throws(SetupLink.Problem) {
        switch try SetupLink(in: text) {
        case .add(let link): sheet = .link(link)
        case .pair(let link): confirm(link)
        }
    }

    func receive(_ link: PairingLink) { confirm(link, isShared: true) }

    private func confirm(_ link: PairingLink, isShared: Bool = false) {
        sheet = .pair(Pairing(link: link, isShared: isShared, exchange: exchange, isReady: { [weak self] in self?.isReady() ?? false },
                              save: { [weak self] in self?.finish(link, with: $0) ?? false }))
    }

    func shareTargets(for machine: Machine) -> [Machine] {
        machines.map(\.machine).filter { $0.id != machine.id && $0.address != machine.address && !isOwn($0) }
    }

    private func isReady() -> Bool {
        if !isLoaded { load() }
        return isLoaded
    }

    private func store(_ link: PairingLink, with reply: PairingReply) -> Bool {
        let saved = existing(at: link.address)
        var machine = saved ?? Machine(name: link.displayName, address: link.address, token: reply.token)
        machine.token = reply.token
        if saved == nil, reply.name.hasPrefix(link.name ?? ""), !reply.name.isEmpty {
            machine.name = String(reply.name.prefix(Machine.maxNameLength))
        }
        return put(machine)
    }

    private func finish(_ link: PairingLink, with reply: PairingReply) -> Bool {
        guard store(link, with: reply) else { return false }
        path = []
        sheet = nil
        return true
    }

    func existing(at address: MachineAddress) -> Machine? {
        machines.first { $0.machine.address == address }?.machine
    }

    func accept(_ link: MachineLink) {
        put(Machine(id: existing(at: link.address)?.id ?? UUID(), name: link.name, address: link.address, token: link.token))
        path = []
        sheet = nil
    }

    func refresh() async {
        let machines = machines.map(\.machine)
        await withTaskGroup(of: Void.self) { group in
            for poller in pollers { group.addTask { await poller.refresh() } }
            group.addTask { [ai] in await ai.load(machines) }
        }
    }

    func startPolling() {
        updateLocal()
        let client = AgentClient()
        self.client = client
        let localSource = localSource
        pollers = devices.map { state in
            state.resume()
            return SnapshotPoller { [weak self, weak state] in
                guard let state, self?.streamed != state.id else { return true } // its stream has newer values
                do throws(AgentProblem) {
                    let sample = if state.machine.isLocal, let localSource {
                        try await localSource.sample(detail: false)
                    } else {
                        try await client.snapshot(of: state.machine)
                    }
                    guard !Task.isCancelled else { return true }
                    state.receive(sample)
                    return true
                } catch {
                    let own = await self?.ownSample(state, after: error, detail: false)
                    guard !Task.isCancelled else { return true }
                    if let own {
                        state.receive(own, directly: true)
                        return true
                    }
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

    private func openLocalStream(_ state: MachineState, interval: Int) {
        guard let localSource, localStream == nil else { return }
        let directly = !state.machine.isLocal
        let stream = SnapshotPoller(interval: .milliseconds(interval)) { [weak state] in
            guard let state else { return true }
            do throws(AgentProblem) {
                let sample = try await localSource.sample(detail: true)
                guard !Task.isCancelled else { return true }
                state.receive(sample, directly: directly)
                return true
            } catch {
                guard !Task.isCancelled else { return true }
                state.fail(error)
                return false
            }
        }
        localStream = stream
        streamed = state.id
        stream.start()
    }

    func openStream(_ id: Machine.ID) {
        guard let state = state(id) else { return }
        state.resume()
        let interval = ProcessInfo.processInfo.isLowPowerModeEnabled ? 2000 : 1000
        if state.machine.isLocal {
            openLocalStream(state, interval: interval)
            return
        }
        let stream = LiveStream(machine: state.machine, interval: interval) { [weak self, weak state] event in
            guard let self, let state else { return }
            switch event {
            case .sample(let sample):
                localStream?.stop()
                localStream = nil
                state.receive(sample)
            case .dropped(let problem):
                if problem != .badToken, localSource != nil, isOwn(state.machine) {
                    openLocalStream(state, interval: interval)
                } else {
                    state.fail(problem)
                }
            }
        }
        self.stream = stream
        streamed = id
        stream.open()
    }

    func closeStream() {
        stream?.close()
        stream = nil
        localStream?.stop()
        localStream = nil
        streamed = nil
    }
}
