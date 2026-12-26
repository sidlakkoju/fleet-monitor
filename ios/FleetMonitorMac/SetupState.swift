import Foundation

struct SetupStatus: Decodable, Equatable, Sendable {
    enum Tailscale: String, Decodable, Sendable {
        case missing, disconnected, connected, unknown

        init(from decoder: Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    struct Monitoring: Decodable, Equatable, Sendable {
        var on = false
        var answers = false
    }

    struct AI: Decodable, Equatable, Sendable {
        var on = false
        var tools: [String] = []

        var found: String {
            tools.isEmpty ? "No Claude Code, Codex or Grok Build login found" : "Found \(tools.joined(separator: ", "))"
        }
    }

    struct Pairing: Decodable, Equatable, Sendable {
        var link: String
        var qr: [String]
        var secs: Double
    }

    var tailscale: Tailscale
    var monitoring: Monitoring
    var ai: AI
    var pairing: Pairing?
    var error: String?
}

enum SetupAction: String, Sendable {
    case status, pair
    case monitoringOn = "monitoring-on"
    case monitoringOff = "monitoring-off"
    case aiOn = "ai-on"
    case aiOff = "ai-off"
}

enum ServiceState: Sendable {
    case off, on, needsApproval
}

enum SetupStep: Hashable {
    case move, approve, getTailscale, openTailscale, showCode

    var reason: String {
        switch self {
        case .move: "Move Fleety to the Applications folder first, so it can stay in the background."
        case .approve: "Allow Fleety in the background: turn on Fleety in Login Items."
        case .getTailscale: "Install Tailscale to reach this computer from your other devices."
        case .openTailscale: "Connect Tailscale to reach this computer from your other devices."
        case .showCode: "See this computer on your iPhone."
        }
    }

    var button: String {
        switch self {
        case .move: "Move to Applications"
        case .approve: "Open System Settings"
        case .getTailscale: "Get Tailscale"
        case .openTailscale: "Open Tailscale"
        case .showCode: "Show code"
        }
    }
}

struct SetupState: Equatable, Sendable {
    var status: SetupStatus
    var service: ServiceState
    var isInstalled: Bool

    var monitoringIsOn: Bool { status.monitoring.on || service != .off }
    var aiIsOn: Bool { monitoringIsOn && status.ai.on }

    var steps: [SetupStep] {
        var steps: [SetupStep] = isInstalled ? [] : [.move]
        guard monitoringIsOn else { return steps }
        if service == .needsApproval { steps.append(.approve) }
        switch status.tailscale {
        case .missing: steps.append(.getTailscale)
        case .disconnected: steps.append(.openTailscale)
        case .connected, .unknown: break
        }
        if status.monitoring.answers { steps.append(.showCode) }
        return steps
    }

    var opensByItself: Bool { !monitoringIsOn && !status.monitoring.answers }

    static func isInstalled(_ app: URL, home: URL) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        return ["/Applications/", home.resolvingSymlinksInPath().path + "/Applications/"].contains { path.hasPrefix($0) }
    }
}

struct BundledAgent: Equatable, Sendable {
    static let folder = "Contents/Library/LaunchAgents"

    var plistName: String
    var program: URL
    var arguments: [String]

    init?(plist: Data, named name: String, in bundle: URL) {
        struct Plist: Decodable {
            var BundleProgram: String
            var ProgramArguments: [String]
        }
        guard let values = try? PropertyListDecoder().decode(Plist.self, from: plist) else { return nil }
        plistName = name
        program = bundle.appending(path: values.BundleProgram)
        arguments = Array(values.ProgramArguments.dropFirst())
    }

    func arguments(for action: SetupAction) -> [String] { ["-setup", action.rawValue] + arguments }
}
