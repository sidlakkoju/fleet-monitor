import Foundation

enum ShareProblem: Error, Equatable, Sendable {
    case oldAgent(String)
    case noApp(String)
    case full(String)
    case machine(String, AgentProblem)

    var text: String {
        switch self {
        case .oldAgent(let name): "The agent on \(name) is too old to share. Update Fleety there first."
        case .noApp(let name): "\(name) has no Fleety app that can receive this. Make a link instead and open it there."
        case .full(let name): "Too many shared machines wait on \(name). Open Fleety there first."
        case .machine(let name, let problem): "\(name): \(problem.text)"
        }
    }
}

extension AgentClient {
    func shareLink(for machine: Machine) async throws(ShareProblem) -> PairingLink {
        struct Reply: Decodable {
            var v: Int
            var code: String
        }
        let (data, status) = try await post("/v1/pair-code", body: [:], to: machine)
        try Self.check(status, of: machine)
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data), reply.v == 1, PairingLink.isValidCode(reply.code) else {
            throw .machine(machine.name, .agent("It sent data this app cannot read."))
        }
        return PairingLink(name: machine.name, address: machine.address, code: reply.code)
    }

    func offer(_ link: PairingLink, to machine: Machine) async throws(ShareProblem) {
        let (_, status) = try await post("/v1/offers", body: ["link": link.text], to: machine)
        try Self.check(status, of: machine)
    }

    private func post(_ path: String, body: [String: String], to machine: Machine) async throws(ShareProblem) -> (Data, Int) {
        do {
            var request = Self.request(machine, scheme: "http", path: path)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw AgentProblem.agent("It did not reply like a Fleety agent.") }
            return (data, http.statusCode)
        } catch {
            throw .machine(machine.name, AgentProblem(error))
        }
    }

    static func check(_ status: Int, of machine: Machine) throws(ShareProblem) {
        switch status {
        case 404, 405: throw .oldAgent(machine.name)
        case 409: throw .noApp(machine.name)
        case 429: throw .full(machine.name)
        default: if let problem = AgentProblem(status: status) { throw .machine(machine.name, problem) }
        }
    }
}
