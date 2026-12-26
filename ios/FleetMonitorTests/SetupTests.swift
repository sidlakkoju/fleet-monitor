#if os(macOS)
import Foundation
import Testing
@testable import FleetMonitor

private let link = "fleety://pair?host=100.64.0.7&port=9977&code=abcdefgh23456789&name=my-mac"

private actor FakeComputer: SetupAgent, SetupService {
    var status = SetupStatus(tailscale: .connected, monitoring: .init(), ai: .init())
    var service = ServiceState.off
    var needsApproval = false
    var print = "new"
    var failing: Set<String> = []
    var registerFailures = 0
    var log: [String] = []

    func set(_ change: @Sendable (isolated FakeComputer) -> Void) { change(self) }

    func run(_ action: SetupAction) async throws -> SetupStatus {
        if action != .status { log.append(action.rawValue) }
        if failing.contains(action.rawValue) {
            var reply = status
            reply.error = "it broke"
            return reply
        }
        switch action {
        case .monitoringOn, .monitoringOff: status.monitoring.on = false
        case .aiOn: status.ai.on = true
        case .aiOff: status.ai.on = false
        case .pair:
            var reply = status
            reply.pairing = .init(link: link, qr: ["1"], secs: 600)
            return reply
        case .status: break
        }
        return status
    }

    func state() -> ServiceState { service }
    func fingerprint() -> String? { print }

    func register() throws {
        log.append("register")
        if registerFailures > 0 {
            registerFailures -= 1
            throw SetupProblem(text: "Not now.")
        }
        service = needsApproval ? .needsApproval : .on
        if needsApproval { throw SetupProblem(text: "Operation not permitted") }
        status.monitoring.answers = true
    }

    func unregister() {
        log.append("unregister")
        service = .off
        status.monitoring.answers = false
    }
}

private struct FakeHelper: SetupHelper {
    var isInstalled = true
    func moveToApplications() async throws { throw SetupProblem(text: "Another Fleety is open.") }
    func quit() async { Issue.record("quit after a failed move") }
    func openLoginItems() {}
    func getTailscale() {}
    func openTailscale() {}
}

private struct FakeMac: LocalSource {
    var name = "my-mac"
    func hosts() -> Set<String> { ["my-mac", "100.64.0.7"] }
    func sample(detail: Bool) async throws(AgentProblem) -> Sample { throw .unreachable(.dropped) }
}

struct SetupStateTests {
    private func state(_ service: ServiceState = .off, tailscale: SetupStatus.Tailscale = .connected, script: Bool = false, answers: Bool = false,
                       ai: Bool = false, isInstalled: Bool = true) -> SetupState {
        SetupState(status: .init(tailscale: tailscale, monitoring: .init(on: script, answers: answers), ai: .init(on: ai)), service: service,
                   isInstalled: isInstalled)
    }

    @Test func readsTheAgentsAnswer() throws {
        let json = """
            {"v":1,"version":"0.2.0","tailscale":"disconnected","monitoring":{"supported":true,"on":true,"answers":false,"version":"0.1","byApp":false},
            "ai":{"on":true,"tools":["Claude","Codex"]},"access":"not_needed","pairing":{"link":"fleety://pair","qr":["10","01"],"secs":600},"error":"no"}
            """
        let status = try JSONDecoder().decode(SetupStatus.self, from: Data(json.utf8))
        #expect(status == SetupStatus(tailscale: .disconnected, monitoring: .init(on: true, answers: false), ai: .init(on: true, tools: ["Claude", "Codex"]),
                                      pairing: .init(link: "fleety://pair", qr: ["10", "01"], secs: 600), error: "no"))
        #expect(status.ai.found == "Found Claude, Codex")
        #expect(SetupStatus.AI().found == "No Claude Code, Codex or Grok Build login found")
    }

    @Test func survivesATailscaleStateItDoesNotKnow() throws {
        let json = #"{"tailscale":"asleep","monitoring":{"on":false,"answers":false},"ai":{"on":false,"tools":[]}}"#
        #expect(try JSONDecoder().decode(SetupStatus.self, from: Data(json.utf8)).tailscale == .unknown)
    }

    @Test func rowsShowOnlyWhileTheyAreNeeded() {
        #expect(state().steps == [])
        #expect(state(tailscale: .missing).steps == [])
        #expect(state(isInstalled: false).steps == [.move])
        #expect(state(.on).steps == [])
        #expect(state(.on, tailscale: .missing).steps == [.getTailscale])
        #expect(state(.on, tailscale: .disconnected).steps == [.openTailscale])
        #expect(state(.on, tailscale: .unknown).steps == [])
        #expect(state(.needsApproval, tailscale: .missing).steps == [.approve, .getTailscale])
        #expect(state(.on, answers: true).steps == [.showCode])
        #expect(state(script: true, answers: true).steps == [.showCode])
    }

    @Test func switchesShowWhatRuns() {
        #expect(!state(ai: true).aiIsOn)
        #expect(state(.on, ai: true).aiIsOn)
        #expect(state(script: true).monitoringIsOn)
        #expect(state(.needsApproval).monitoringIsOn)
    }

    @Test func opensByItselfOnlyWithoutAnAgent() {
        #expect(state().opensByItself)
        #expect(!state(.on).opensByItself)
        #expect(!state(.needsApproval).opensByItself)
        #expect(!state(script: true).opensByItself)
        #expect(!state(answers: true).opensByItself)
    }

    @Test func knowsAnApplicationsFolder() {
        let home = URL(filePath: "/Users/me")
        for path in ["/Applications/Fleety.app", "/Applications/Tools/Fleety.app", "/Users/me/Applications/Fleety.app"] {
            #expect(SetupState.isInstalled(URL(filePath: path), home: home))
        }
        for path in ["/Volumes/Fleety/Fleety.app", "/Users/me/Downloads/Fleety.app", "/private/var/folders/x/AppTranslocation/1/d/Fleety.app"] {
            #expect(!SetupState.isInstalled(URL(filePath: path), home: home))
        }
    }

    @Test func runsTheAgentOfTheLaunchAgent() throws {
        let plist = try PropertyListSerialization.data(fromPropertyList: [
            "Label": "x.agent", "BundleProgram": "Contents/MacOS/fleet-agent", "ProgramArguments": ["fleet-agent", "-port", "9"],
        ], format: .xml, options: 0)
        let agent = try #require(BundledAgent(plist: plist, named: "x.agent.plist", in: URL(filePath: "/A.app")))
        #expect(agent.program.path == "/A.app/Contents/MacOS/fleet-agent")
        #expect(agent.arguments(for: .monitoringOn) == ["-setup", "monitoring-on", "-port", "9"])
        #expect(BundledAgent(plist: Data(), named: "x", in: URL(filePath: "/A.app")) == nil)
    }
}

@MainActor
struct ComputerSetupTests {
    private let computer = FakeComputer()
    private let defaults: UserDefaults
    private let model = FleetModel(vault: MemoryVault([]), showsSidebar: true, localSource: FakeMac(),
                                   exchange: { _ in PairingReply(name: "my-mac", token: String(repeating: "a", count: 64)) })

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "setup-\(UUID().uuidString)"))
    }

    private func setup(isInstalled: Bool = true) -> ComputerSetup {
        ComputerSetup(agent: computer, service: computer, helper: FakeHelper(isInstalled: isInstalled), model: model, defaults: defaults, retryWait: .zero)
    }

    private func isShown() -> Bool { model.sheet?.id == "setup" }

    @Test func opensOnce() async {
        await setup().start()
        #expect(isShown())
        model.sheet = nil
        await setup().start()
        #expect(!isShown())
    }

    @Test func staysClosedWhenAnAgentRuns() async {
        await computer.set { $0.status.monitoring.on = true }
        await setup().start()
        #expect(!isShown())
        await computer.set { $0.status.monitoring.on = false }
        await setup().start()
        #expect(!isShown())
    }

    @Test func opensAgainAfterTheMove() async {
        defaults.set(true, forKey: ComputerSetup.Key.wasShown)
        defaults.set(true, forKey: ComputerSetup.Key.shows)
        await setup().start()
        #expect(isShown())
    }

    @Test func doesNotCoverAnotherSheet() async {
        model.sheet = .settings(.paste)
        await setup().start()
        #expect(model.sheet?.id == "settings")
        model.sheet = nil
        await setup().start()
        #expect(isShown())
    }

    @Test func aiTurnsMonitoringOnToo() async {
        let setup = setup()
        await setup.refresh()
        await setup.setAI(true)
        #expect(await computer.log == ["monitoring-on", "register", "ai-on"])
        #expect(setup.monitoringIsOn && setup.aiIsOn && setup.problem == nil && setup.busy == nil)
        #expect(model.reloads == 1)
        await setup.setAI(false)
        #expect(setup.monitoringIsOn && !setup.aiIsOn)
    }

    @Test func monitoringOffTurnsAIOffFirst() async {
        await computer.set { $0.status.ai.on = true; $0.service = .on }
        let setup = setup()
        await setup.refresh()
        await setup.setMonitoring(false)
        #expect(await computer.log == ["ai-off", "unregister", "monitoring-off"])
        #expect(!setup.monitoringIsOn && !setup.aiIsOn)
        #expect(await computer.status.ai.on == false)
    }

    @Test func aFailureFlipsBackAndSkipsTheRest() async {
        await computer.set { $0.failing = ["monitoring-on"] }
        let setup = setup()
        await setup.refresh()
        await setup.setAI(true)
        #expect(await computer.log == ["monitoring-on"])
        #expect(!setup.aiIsOn && !setup.monitoringIsOn && setup.problem == "It broke.")
        await setup.refresh()
        #expect(setup.problem == "It broke.")
    }

    @Test func aFailedRegistrationIsReported() async {
        await computer.set { $0.registerFailures = 1 }
        let setup = setup()
        await setup.refresh()
        await setup.setMonitoring(true)
        #expect(!setup.monitoringIsOn && setup.problem == "Not now.")
    }

    @Test func approvalIsAStepAndNotAFailure() async {
        await computer.set { $0.needsApproval = true }
        let setup = setup()
        await setup.refresh()
        await setup.setMonitoring(true)
        #expect(setup.problem == nil && setup.monitoringIsOn && setup.state?.steps == [.approve])
        await computer.set { $0.service = .on }
        await setup.refresh()
        #expect(setup.state?.steps == [])
    }

    @Test func takesOverFromTheInstallScript() async {
        await computer.set { $0.status.monitoring.on = true; $0.status.monitoring.answers = true }
        let setup = setup()
        await setup.start()
        #expect(await computer.log.isEmpty)
        await setup.setMonitoring(false)
        #expect(await computer.log == ["monitoring-off"])
        await setup.setMonitoring(true)
        #expect(await computer.log == ["monitoring-off", "monitoring-on", "register"])
    }

    @Test func nothingTurnsOnOutsideApplications() async {
        let setup = setup(isInstalled: false)
        await setup.refresh()
        #expect(!setup.canSwitchOn() && setup.state?.steps == [.move])
        await setup.setMonitoring(true)
        #expect(await computer.log.isEmpty)
        await setup.perform(.move)
        #expect(setup.problem == "Another Fleety is open.")
    }

    @Test func showsACode() async {
        await computer.set { $0.service = .on; $0.status.monitoring.answers = true }
        let setup = setup()
        await setup.refresh()
        await setup.perform(.showCode)
        #expect(setup.pairing?.qr == ["1"])
        await setup.refresh()
        #expect(setup.pairing != nil)
        setup.close()
        #expect(setup.pairing == nil)
    }

    @Test func addsThisMacOnceItsAgentAnswers() async {
        let setup = setup()
        await setup.refresh()
        #expect(model.machines.isEmpty)
        await setup.setMonitoring(true)
        await setup.refresh()
        #expect(model.machines.map(\.machine.address.host) == ["100.64.0.7"] && !model.showsLocal)
        model.delete([model.machines[0].id])
        await setup.refresh()
        #expect(model.machines.isEmpty)
    }

    @Test func aNewAgentReplacesTheOneThatRuns() async {
        await computer.set { $0.service = .on; $0.registerFailures = 2 }
        defaults.set("old", forKey: ComputerSetup.Key.agent)
        await setup().start()
        #expect(await computer.log == ["unregister", "register", "register", "register"])
        #expect(defaults.string(forKey: ComputerSetup.Key.agent) == "new")
        await setup().start()
        #expect(await computer.log.count == 4)
    }

    @Test(arguments: [ServiceState.off, .needsApproval])
    func anUpgradeStartsNothingThatDidNotRun(service: ServiceState) async {
        await computer.set { $0.service = service; $0.status.monitoring.on = service == .off }
        await setup().start()
        #expect(await computer.log.isEmpty)
    }

    @Test func aCopyOutsideApplicationsUpgradesNothing() async {
        await computer.set { $0.service = .on }
        await setup(isInstalled: false).start()
        #expect(await computer.log.isEmpty)
    }
}

struct AppMoverTests {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func app(in folder: String, id: String = "test.fleety", text: String) throws -> URL {
        let app = root.appending(path: "\(folder)/Fleety.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "Text": text], format: .xml, options: 0)
            .write(to: app.appending(path: "Contents/Info.plist"))
        return app
    }

    private func mover(_ app: URL, running: Set<String> = []) -> AppMover {
        AppMover(app: app, id: "test.fleety", running: running, folders: [root.appending(path: "Applications")],
                 discard: { try FileManager.default.removeItem(at: $0) })
    }

    @Test func movesAndClearsTheDownloadMark() async throws {
        let app = try app(in: "Downloads", text: "new")
        setxattr(app.path, "com.apple.quarantine", "0081", 4, 0, 0)
        let moved = try await mover(app).move()
        #expect(moved.path.hasSuffix("/Applications/Fleety.app"))
        #expect(getxattr(moved.path, "com.apple.quarantine", nil, 0, 0, 0) == -1)
        #expect(!FileManager.default.fileExists(atPath: app.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "Applications").path) == ["Fleety.app"])
    }

    @Test func keepsAnotherAppAndAnOpenOne() async throws {
        let app = try app(in: "Downloads", text: "new")
        let old = try self.app(in: "Applications", id: "test.other", text: "old")
        await #expect(throws: SetupProblem.self) { try await mover(app).move() }
        _ = try self.app(in: "Applications", text: "old")
        await #expect(throws: SetupProblem.self) { try await mover(app, running: [old.resolvingSymlinksInPath().path]).move() }
        #expect(FileManager.default.fileExists(atPath: app.path) && FileManager.default.fileExists(atPath: old.path))
    }

    @Test func replacesAnOlderFleety() async throws {
        let app = try app(in: "Downloads", text: "new")
        _ = try self.app(in: "Applications", text: "old")
        let moved = try await mover(app).move()
        #expect(NSDictionary(contentsOf: moved.appending(path: "Contents/Info.plist"))?["Text"] as? String == "new")
    }
}
#endif
