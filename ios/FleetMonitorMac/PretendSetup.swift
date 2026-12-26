#if DEBUG
import Foundation

actor PretendComputer: SetupAgent, SetupService {
    private var status: SetupStatus
    private var service: ServiceState
    private let needsApproval: Bool

    init(_ scene: String) {
        let words = Set(scene.split(separator: ",").map(String.init))
        let waits = words.contains("approval")
        let isOn = waits || words.contains("on")
        let tailscale: SetupStatus.Tailscale = words.contains("missing") ? .missing : words.contains("disconnected") ? .disconnected : .connected
        needsApproval = waits
        service = !isOn ? .off : waits ? .needsApproval : .on
        status = SetupStatus(tailscale: tailscale, monitoring: .init(answers: isOn && !waits && tailscale == .connected),
                             ai: .init(on: isOn, tools: words.contains("notools") ? [] : ["Claude", "Codex"]))
    }

    func state() -> ServiceState { service }
    func fingerprint() -> String? { nil }

    func register() async throws {
        service = needsApproval ? .needsApproval : .on
        status.monitoring.answers = !needsApproval && status.tailscale == .connected
    }

    func unregister() async throws {
        service = .off
        status.monitoring.answers = false
    }

    func run(_ action: SetupAction) async throws -> SetupStatus {
        if action != .status { try await Task.sleep(for: .seconds(1)) }
        switch action {
        case .aiOn: status.ai.on = true
        case .aiOff: status.ai.on = false
        case .pair:
            var reply = status
            reply.pairing = .init(link: "", qr: Self.code, secs: 600)
            return reply
        case .status, .monitoringOn, .monitoringOff: break
        }
        return status
    }

    private static let code: [String] = {
        let size = 29
        func finder(_ x: Int, _ y: Int) -> Bool? {
            guard (0..<8).contains(x), (0..<8).contains(y) else { return nil }
            let ring = max(abs(x - 3), abs(y - 3))
            return ring != 2 && ring < 4
        }
        return (0..<size).map { y in
            (0..<size).map { x in
                let isBlack = finder(x, y) ?? finder(size - 1 - x, y) ?? finder(x, size - 1 - y) ?? ((x * 7 + y * 13 + x * y) % 5 < 2)
                return isBlack ? "1" : "0"
            }.joined()
        }
    }()
}

struct PretendHelper: SetupHelper {
    var isInstalled: Bool
    func moveToApplications() async throws {}
    func quit() async {}
    func openLoginItems() {}
    func getTailscale() {}
    func openTailscale() {}
}

extension ComputerSetup {
    static func pretend(_ scene: String, model: FleetModel) -> ComputerSetup {
        let computer = PretendComputer(scene)
        let defaults = UserDefaults(suiteName: "com.sidlakkoju.fleetmonitor.pretend") ?? .standard
        defaults.removePersistentDomain(forName: "com.sidlakkoju.fleetmonitor.pretend")
        return ComputerSetup(agent: computer, service: computer, helper: PretendHelper(isInstalled: !scene.contains("elsewhere")), model: model,
                             defaults: defaults)
    }
}
#endif
