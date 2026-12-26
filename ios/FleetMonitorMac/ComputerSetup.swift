import Foundation
import Observation

struct SetupProblem: Error, Equatable {
    var text: String
}

protocol SetupAgent: Sendable {
    func run(_ action: SetupAction) async throws -> SetupStatus
}

protocol SetupService: Sendable {
    func state() async -> ServiceState
    func register() async throws
    func unregister() async throws
    func fingerprint() async -> String?
}

@MainActor
protocol SetupHelper {
    var isInstalled: Bool { get }
    func moveToApplications() async throws
    func quit() async
    func openLoginItems()
    func getTailscale()
    func openTailscale()
}

@MainActor
@Observable
final class ComputerSetup {
    enum Control: Equatable {
        case monitoring, ai, connection
        case step(SetupStep)
    }

    enum Key {
        static let wasShown = "setupWasShown"
        static let shows = "showsSetup"
        static let connects = "setupConnects"
        static let agent = "setupAgent"
    }

    private(set) var state: SetupState?
    private(set) var busy: Control?
    private(set) var problem: String?
    private(set) var pairing: SetupStatus.Pairing?

    @ObservationIgnored private let agent: SetupAgent
    @ObservationIgnored private let service: SetupService
    @ObservationIgnored private let helper: SetupHelper
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let model: FleetModel
    @ObservationIgnored private let retryWait: Duration
    @ObservationIgnored private var wanted: Bool?
    @ObservationIgnored private var pairingEnds = Date.distantPast
    @ObservationIgnored private var connectsAfter = Date.distantPast
    @ObservationIgnored private var hasStarted = false

    static let pollEvery = Duration.seconds(2)
    static let connectEvery = 30.0
    static let registerTries = 4

    init(agent: SetupAgent, service: SetupService, helper: SetupHelper, model: FleetModel, defaults: UserDefaults = .standard,
         retryWait: Duration = .seconds(1)) {
        self.agent = agent
        self.service = service
        self.helper = helper
        self.model = model
        self.defaults = defaults
        self.retryWait = retryWait
    }

    var monitoringIsOn: Bool {
        if busy == .monitoring, let wanted { return wanted }
        return state?.monitoringIsOn ?? false
    }

    var aiIsOn: Bool {
        if busy == .ai, let wanted { return wanted }
        return state?.aiIsOn ?? false
    }

    var canSwitch: Bool { busy == nil && state != nil }
    func canSwitchOn() -> Bool { canSwitch && state?.isInstalled == true }

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true
        await upgrade()
        await refresh()
        guard let state else { return }
        if defaults.bool(forKey: Key.shows) || (!defaults.bool(forKey: Key.wasShown) && state.opensByItself) {
            guard model.sheet == nil else { return }
            model.sheet = .setup
        }
        defaults.set(true, forKey: Key.wasShown)
    }

    func poll() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: Self.pollEvery)
        }
    }

    func refresh() async {
        if pairing != nil, pairingEnds <= .now { pairing = nil }
        guard busy == nil else { return }
        await read()
        await connect()
    }

    func close() {
        pairing = nil
        problem = nil
        model.sheet = nil
    }

    func setMonitoring(_ on: Bool) async {
        await change(.monitoring, to: on) { [self] in
            if on { try await startAgent() } else { try await stopAgent() }
        }
    }

    func setAI(_ on: Bool) async {
        let isMonitoring = state?.monitoringIsOn == true
        await change(.ai, to: on) { [self] in
            if on, !isMonitoring { try await startAgent() }
            try await run(on ? .aiOn : .aiOff)
            if on { defaults.set(true, forKey: Key.connects) }
        }
    }

    func perform(_ step: SetupStep) async {
        guard busy == nil else { return }
        switch step {
        case .move:
            await change(.step(step)) { [self] in try await helper.moveToApplications() }
            guard problem == nil else { return }
            close()
            await helper.quit()
        case .showCode:
            await change(.step(step)) { [self] in
                pairing = nil
                pairing = try await run(.pair).pairing
                pairingEnds = .now.addingTimeInterval(pairing?.secs ?? 0)
            }
        case .approve: helper.openLoginItems()
        case .getTailscale: helper.getTailscale()
        case .openTailscale: helper.openTailscale()
        }
    }

    private func change(_ control: Control, to value: Bool? = nil, _ work: () async throws -> Void) async {
        guard busy == nil, state != nil else { return }
        if value == true, state?.isInstalled != true { return }
        busy = control
        wanted = value
        problem = nil
        if value != nil { pairing = nil }
        var failure: String?
        do { try await work() } catch { failure = Self.text(error) }
        await read()
        if let failure { problem = failure }
        busy = nil
        wanted = nil
        if value != nil { model.reload() }
    }

    private func startAgent() async throws {
        try await run(.monitoringOn)
        try await register()
        defaults.set(true, forKey: Key.connects)
    }

    private func stopAgent() async throws {
        if state?.status.ai.on == true { try await run(.aiOff) }
        if await service.state() != .off { try await service.unregister() }
        defaults.removeObject(forKey: Key.agent)
        defaults.removeObject(forKey: Key.connects)
        try await run(.monitoringOff)
    }

    private func register() async throws {
        do { try await service.register() } catch {
            guard await service.state() != .off else { throw error }
        }
        defaults.set(await service.fingerprint(), forKey: Key.agent)
    }

    private func upgrade() async {
        guard helper.isInstalled, await service.state() == .on, let new = await service.fingerprint(),
              new != defaults.string(forKey: Key.agent)
        else { return }
        busy = .monitoring
        defer { busy = nil }
        do {
            try await service.unregister()
            for attempt in 1...Self.registerTries {
                do {
                    try await register()
                    return
                } catch where attempt < Self.registerTries {
                    try? await Task.sleep(for: retryWait)
                }
            }
        } catch {
            problem = Self.text(error)
        }
    }

    @discardableResult
    private func run(_ action: SetupAction) async throws -> SetupStatus {
        let status = try await agent.run(action)
        if let error = status.error { throw SetupProblem(text: Self.sentence(error)) }
        return status
    }

    private func read() async {
        let status: SetupStatus
        do { status = try await agent.run(.status) } catch {
            if state == nil { problem = Self.text(error) }
            return
        }
        let new = SetupState(status: status, service: await service.state(), isInstalled: helper.isInstalled)
        if state == nil { problem = nil }
        if new != state { state = new }
    }

    private func connect() async {
        guard busy == nil, pairing == nil, state?.status.monitoring.answers == true, defaults.bool(forKey: Key.connects),
              connectsAfter <= .now
        else { return }
        connectsAfter = .now.addingTimeInterval(Self.connectEvery)
        if !model.hasOwnMachine {
            busy = .connection
            defer { busy = nil }
            guard let link = try? await run(.pair).pairing?.link, await model.addOwnMachine(link) else { return }
        }
        defaults.removeObject(forKey: Key.connects)
    }

    private static func text(_ error: Error) -> String {
        (error as? SetupProblem)?.text ?? sentence(error.localizedDescription)
    }

    static func sentence(_ text: String) -> String {
        let text = text.prefix(1).uppercased() + text.dropFirst()
        return text.last.map { ".!?".contains($0) } ?? true ? text : text + "."
    }
}
