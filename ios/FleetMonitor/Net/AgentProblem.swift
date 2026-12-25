import Foundation

enum AgentProblem: Error, Equatable, Sendable {
    enum Reason: Equatable, Sendable { case noAnswer, refused, unknownName, offline, dropped }

    case unreachable(Reason)
    case badToken
    case agent(String)
    case blocked

    init(_ error: Error, response: URLResponse? = nil) {
        if let problem = error as? AgentProblem {
            self = problem
            return
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 101, let problem = AgentProblem(status: http.statusCode) {
            self = problem
            return
        }
        if error is DecodingError {
            self = .agent("It sent data this app cannot read.")
            return
        }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            self = .unreachable(.dropped)
            return
        }
        switch nsError.code {
        case NSURLErrorTimedOut: self = .unreachable(.noAnswer)
        case NSURLErrorCannotConnectToHost: self = .unreachable(.refused)
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: self = .unreachable(.unknownName)
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed, NSURLErrorInternationalRoamingOff: self = .unreachable(.offline)
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: self = .blocked
        case NSURLErrorCannotParseResponse, NSURLErrorBadServerResponse: self = .agent("It did not reply like a Fleety agent.")
        default: self = .unreachable(.dropped)
        }
    }

    init?(status: Int) {
        switch status {
        case 200...299: return nil
        case 401, 403: self = .badToken
        default: self = .agent("It replied with HTTP \(status).")
        }
    }

    var title: String {
        switch self {
        case .unreachable: "Unreachable"
        case .badToken: "Token rejected"
        case .agent: "Agent error"
        case .blocked: "Address blocked"
        }
    }

    var text: String {
        switch self {
        case .unreachable(.noAnswer): "No answer. The machine may be off or asleep."
        case .unreachable(.refused): "Nothing is listening. The agent may not be running."
        case .unreachable(.unknownName): "Name not found. Check the name and that Tailscale is on."
        case .unreachable(.offline): "This \(Device.name) has no connection."
        case .unreachable(.dropped): "The connection dropped."
        case .badToken: "Check the token for this machine in Settings."
        case .agent(let detail): "The machine answered, but the agent failed. \(detail)"
        case .blocked: "\(Device.system) allows only Tailscale addresses."
        }
    }

    var isUnreachable: Bool {
        if case .unreachable = self { true } else { false }
    }
}
