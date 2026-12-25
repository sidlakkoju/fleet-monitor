import Foundation
import Security
import Testing
@testable import FleetMonitor

@MainActor
private final class Recorder: ActivityDriver {
    var calls: [String] = []
    func startPolling() { calls.append("poll") }
    func stopPolling() { calls.append("stop poll") }
    func openStream(_ id: Machine.ID) { calls.append("open") }
    func closeStream() { calls.append("close") }
}

@MainActor
struct ActivityTests {
    private let id = UUID()

    @Test func plans() {
        #expect(ActivityPlan.plan(sceneIsActive: true, screen: .overview) == .poll)
        #expect(ActivityPlan.plan(sceneIsActive: true, screen: .detail(id)) == .stream(id))
        #expect(ActivityPlan.plan(sceneIsActive: true, screen: .other) == .idle)
        for screen in [Screen.overview, .detail(id), .other] {
            #expect(ActivityPlan.plan(sceneIsActive: false, screen: screen) == .idle)
        }
    }

    @Test func overviewToDetailStopsPollingFirst() {
        let recorder = Recorder()
        let activity = Activity(driver: recorder)
        activity.update(sceneIsActive: false, screen: .overview)
        activity.update(sceneIsActive: true, screen: .overview)
        activity.update(sceneIsActive: true, screen: .overview)
        activity.update(sceneIsActive: true, screen: .detail(id))
        activity.update(sceneIsActive: true, screen: .overview)
        #expect(recorder.calls == ["poll", "stop poll", "open", "close", "poll"])
    }

    @Test func backgroundStopsAndForegroundResumes() {
        let recorder = Recorder()
        let activity = Activity(driver: recorder)
        activity.update(sceneIsActive: true, screen: .detail(id))
        activity.update(sceneIsActive: false, screen: .detail(id))
        activity.update(sceneIsActive: false, screen: .detail(id))
        #expect(activity.current == .idle)
        activity.update(sceneIsActive: true, screen: .detail(id))
        #expect(recorder.calls == ["open", "close", "open"])
    }

    @Test func anotherMachineReplacesTheStream() {
        let recorder = Recorder()
        let activity = Activity(driver: recorder)
        activity.update(sceneIsActive: true, screen: .detail(id))
        activity.update(sceneIsActive: true, screen: .detail(UUID()))
        #expect(recorder.calls == ["open", "close", "open"])
    }

    @Test func aSidebarKeepsPollingNextToTheStream() {
        let recorder = Recorder()
        let activity = Activity(driver: recorder)
        activity.update(sceneIsActive: true, screen: .overview, keepsPolling: true)
        activity.update(sceneIsActive: true, screen: .detail(id), keepsPolling: true)
        #expect(activity.current == ActivityPlan(polls: true, streams: id))
        activity.update(sceneIsActive: true, screen: .other, keepsPolling: true)
        #expect(activity.current == .poll)
        activity.update(sceneIsActive: true, screen: .detail(id), keepsPolling: true)
        activity.update(sceneIsActive: false, screen: .detail(id), keepsPolling: true)
        #expect(activity.current == .idle)
        #expect(recorder.calls == ["poll", "open", "close", "open", "stop poll", "close"])
    }

    @Test func historyLoadsBehindASheetOnlyNextToASidebar() {
        for showsSidebar in [false, true] {
            let model = FleetModel(vault: MemoryVault([]), showsSidebar: showsSidebar)
            #expect(!model.historyMayLoad)
            model.sceneIsActive = true
            #expect(model.historyMayLoad)
            model.sheet = .settings(nil)
            #expect(model.historyMayLoad == showsSidebar)
            model.sceneIsActive = false
            model.menuIsOpen = true
            #expect(!model.historyMayLoad)
        }
    }

    @Test func restartKeepsIdleIdle() {
        let recorder = Recorder()
        let activity = Activity(driver: recorder)
        activity.restart()
        #expect(recorder.calls.isEmpty)
        activity.update(sceneIsActive: true, screen: .overview)
        activity.restart()
        #expect(recorder.calls == ["poll", "stop poll", "poll"])
    }

    @Test func modelScreenFollowsPathAndSheet() throws {
        let machine = Machine(name: "box", address: try MachineAddress(host: "127.0.0.1", port: 1), token: "t")
        let model = FleetModel(vault: MemoryVault([machine]))
        #expect(model.screen == .overview)
        model.path = [.detail(machine.id)]
        #expect(model.screen == .detail(machine.id))
        model.sheet = .settings(nil)
        #expect(model.screen == .other)
        model.sheet = nil
        model.delete([machine.id])
        #expect(model.screen == .overview)
    }

    @Test func reorderingMatchesTheList() throws {
        let machines = try ["a", "b", "c", "d"].map { Machine(name: $0, address: try MachineAddress(host: $0), token: "t") }
        let vault = MemoryVault(machines)
        let model = FleetModel(vault: vault)
        model.move(from: IndexSet(integer: 0), to: 3)
        #expect(model.machines.map(\.machine.name) == ["b", "c", "a", "d"])
        model.move(from: IndexSet([1, 3]), to: 0)
        #expect(try vault.load().map(\.name) == ["c", "d", "b", "a"])
    }

    @Test func linkReplacesTheMachineAtTheSameAddress() throws {
        let machine = Machine(name: "box", address: try MachineAddress(host: "box"), token: "old")
        let vault = MemoryVault([machine])
        let model = FleetModel(vault: vault)
        model.open(URL(string: "fleetmonitor://add?name=new&host=box&token=fresh")!)
        guard case .link(let link) = model.sheet else {
            Issue.record("no confirmation")
            return
        }
        #expect(try vault.load() == [machine])
        model.accept(link)
        #expect(model.sheet == nil)
        #expect(try vault.load() == [Machine(id: machine.id, name: "new", address: machine.address, token: "fresh")])
    }

    @Test func badLinkChangesNothing() throws {
        let model = FleetModel(vault: MemoryVault([]))
        model.open(URL(string: "fleetmonitor://add?host=evil.com&token=t")!)
        guard case .badLink = model.sheet else {
            Issue.record("link was not refused")
            return
        }
        #expect(model.machines.isEmpty)
    }

    @Test func backoffDoublesToALimit() {
        var backoff = Backoff(base: 5, limit: 30)
        #expect((0..<5).map { _ in backoff.fail() } == [5, 10, 20, 30, 30])
        backoff.reset()
        #expect(backoff.fail() == 5)
    }
}

@MainActor
struct PollerTests {
    @MainActor private final class Counter {
        var started = 0, running = 0, overlapped = false
        func fetch() async -> Bool {
            started += 1
            running += 1
            if running > 1 { overlapped = true }
            try? await Task.sleep(for: .milliseconds(30))
            running -= 1
            return true
        }
    }

    @Test func refreshWaitsAndNeverOverlapsAndStopStops() async {
        let counter = Counter()
        let poller = SnapshotPoller(interval: .seconds(60)) { await counter.fetch() }
        poller.start()
        await poller.refresh()
        #expect(counter.started == 1)
        async let a: Void = poller.refresh()
        async let b: Void = poller.refresh()
        _ = await (a, b)
        #expect(counter.started == 2)
        #expect(!counter.overlapped)
        poller.stop()
        await poller.refresh()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(counter.started == 2)
    }
}

struct ProblemTests {
    @Test func wording() {
        #expect(AgentProblem(status: 200) == nil)
        #expect(AgentProblem(status: 401) == .badToken)
        #expect(AgentProblem(status: 500)?.isUnreachable == false)
        #expect(AgentProblem(URLError(.timedOut)) == .unreachable(.noAnswer))
        #expect(AgentProblem(URLError(.cannotConnectToHost)) == .unreachable(.refused))
        #expect(AgentProblem(URLError(.cannotFindHost)) == .unreachable(.unknownName))
        let response = HTTPURLResponse(url: URL(string: "http://box")!, statusCode: 401, httpVersion: nil, headerFields: nil)
        #expect(AgentProblem(URLError(.badServerResponse), response: response) == .badToken)
    }
}

struct VaultTests {
    private static let vault = KeychainVault(service: "com.sidlakkoju.fleetmonitor.tests.\(UUID().uuidString)")

    /// A Mac build without a team, signed to run locally, has no access to the data protection keychain.
    private static var hasKeychain: Bool {
        #if os(macOS)
        SecTaskCreateFromSelf(nil).flatMap { SecTaskCopyValueForEntitlement($0, "keychain-access-groups" as CFString, nil) } != nil
        #else
        true
        #endif
    }

    @Test(.enabled(if: hasKeychain, "needs a build signed by a team")) func roundTripInTheKeychain() throws {
        let vault = Self.vault
        #expect(try vault.load().isEmpty)
        let machines = [
            Machine(name: "b", address: try MachineAddress(host: "box"), token: "one"),
            Machine(name: "a", address: try MachineAddress(host: "100.64.1.2", port: 81), token: "two"),
        ]
        try vault.save(machines)
        #expect(try vault.load() == machines)
        try vault.save(machines.reversed())
        #expect(try vault.load() == machines.reversed())
        try vault.save([])
        #expect(try vault.load().isEmpty)
    }
}
