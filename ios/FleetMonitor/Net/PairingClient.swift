import Foundation
import Synchronization

struct PairingReply: Equatable, Sendable {
    var name: String
    var token: String
}

enum PairingProblem: Error, Equatable, Sendable {
    case expired, used, wrong
    case slowDown(seconds: Int)
    case unreachable(AgentProblem.Reason)
    case blocked
    case oldAgent
    case refused
    case failed
    case replyLost
    case badReply
    case notSaved
    case locked

    static let command = "fleet-agent -pair-code"

    init(status: Int, reason: String?, retryAfter: String?) {
        switch status {
        case 401, 404, 405: self = .oldAgent
        case 403: self = .wrong
        case 410: self = reason == "used" ? .used : .expired
        case 429: self = .slowDown(seconds: min(max(retryAfter.flatMap { Int($0) } ?? 60, 1), 3600))
        case 400, 415: self = .refused
        case 500...599: self = .failed
        default: self = .badReply
        }
    }

    init(_ error: Error, wasSent: Bool) {
        if let problem = error as? PairingProblem {
            self = problem
        } else if wasSent {
            self = .replyLost
        } else if case .blocked = AgentProblem(error) {
            self = .blocked
        } else if case .unreachable(let reason) = AgentProblem(error) {
            self = .unreachable(reason)
        } else {
            self = .badReply
        }
    }

    var title: String {
        switch self {
        case .expired: "Setup code expired"
        case .used: "Setup code already used"
        case .wrong: "Setup code not accepted"
        case .slowDown: "Too many tries"
        case .unreachable: "Machine not reached"
        case .blocked: "Address blocked"
        case .oldAgent: "The agent is too old"
        case .refused: "Request not accepted"
        case .failed: "The agent had an error"
        case .replyLost: "No reply"
        case .badReply: "Unexpected reply"
        case .notSaved: "Not saved"
        case .locked: "Keychain not available"
        }
    }

    var text: String {
        switch self {
        case .expired: "A setup code works for 10 minutes."
        case .used: "Each setup code works once."
        case .wrong: "The code is wrong, or a newer one replaced it."
        case .slowDown: "The machine takes no setup codes for now."
        case .unreachable(.offline): "This \(Device.name) has no connection. The code was not used."
        case .unreachable(.refused): "Nothing is listening at this address. The agent may not be running. The code was not used."
        case .unreachable: "Is Tailscale connected on this \(Device.name)? The machine may also be off or asleep. The code was not used."
        case .blocked: "\(Device.system) allows only Tailscale addresses."
        case .oldAgent: "The agent on this machine does not know setup codes. Update it first."
        case .refused: "The app and the agent do not understand each other. Update both."
        case .failed: "The machine answered, but could not finish. The code may be used up."
        case .replyLost: "The machine got the request, but its answer did not arrive. The code may be used up."
        case .badReply: "The answer did not look like one from a Fleety agent."
        case .notSaved: "The machine accepted the code, but this \(Device.name) could not save the token. The code is used up."
        case .locked: "Unlock the \(Device.name) and try again. The code was not used."
        }
    }

    var needsNewCode: Bool {
        switch self {
        case .slowDown, .unreachable, .blocked, .locked: false
        default: true
        }
    }

    var canTryAgain: Bool {
        switch self {
        case .slowDown, .unreachable, .locked: true
        default: false
        }
    }

    var waitSeconds: Int? {
        if case .slowDown(let seconds) = self { seconds } else { nil }
    }
}

enum PairingClient {
    static let timeout = 8.0
    static let maxReplyLength = 16_384

    static func request(for link: PairingLink) throws -> URLRequest {
        var request = URLRequest(url: link.address.url(scheme: "http", path: "/v1/pair"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": link.code])
        request.timeoutInterval = timeout
        return request
    }

    static func exchange(_ link: PairingLink) async throws(PairingProblem) -> PairingReply {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let watcher = SendWatcher()
        let session = URLSession(configuration: config, delegate: watcher, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (bytes, response) = try await session.bytes(for: request(for: link))
            guard response.expectedContentLength <= Int64(maxReplyLength) else { throw PairingProblem.badReply }
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                guard body.count <= maxReplyLength else { throw PairingProblem.badReply }
            }
            guard let http = response as? HTTPURLResponse else { throw PairingProblem.badReply }
            return try read(body, status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
        } catch {
            throw PairingProblem(error, wasSent: watcher.wasSent)
        }
    }

    static func read(_ body: Data, status: Int, retryAfter: String?) throws(PairingProblem) -> PairingReply {
        guard status == 200 else {
            struct Failure: Decodable { var error: String }
            let reason = try? JSONDecoder().decode(Failure.self, from: body).error
            throw PairingProblem(status: status, reason: reason, retryAfter: retryAfter)
        }
        struct Success: Decodable {
            var v: Int
            var name: String?
            var token: String
        }
        guard let reply = try? JSONDecoder().decode(Success.self, from: body), reply.v == 1, Machine.isValidToken(reply.token) else {
            throw .badReply
        }
        return PairingReply(name: Machine.cleanName(reply.name ?? ""), token: reply.token)
    }
}

private final class SendWatcher: NSObject, URLSessionTaskDelegate, Sendable {
    private let sent = Mutex(false)
    var wasSent: Bool { sent.withLock { $0 } }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        sent.withLock { $0 = true }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
