import Foundation

struct MachineLink: Equatable, Sendable {
    var name: String
    var address: MachineAddress
    var token: String

    static let maxLength = 2048

    enum Problem: Error, Equatable {
        case notALink, missing(String), repeated(String), badName, badToken, badAddress(MachineAddress.Problem)

        var text: String {
            switch self {
            case .notALink: "This is not a Fleety setup link."
            case .missing(let field): "The link has no \(field)."
            case .repeated(let field): "The link has more than one \(field)."
            case .badName: "The name in the link is too long."
            case .badToken: "The token in the link is not valid."
            case .badAddress(let problem): "The address in the link is not valid. \(problem.text)"
            }
        }
    }

    init(_ text: String) throws(Problem) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= Self.maxLength,
              let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "fleetmonitor",
              parts.host?.lowercased() == "add",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/"
        else { throw .notALink }

        var fields: [String: String] = [:]
        for item in parts.queryItems ?? [] where ["name", "host", "port", "token"].contains(item.name) {
            guard fields[item.name] == nil else { throw .repeated(item.name) }
            fields[item.name] = item.value ?? ""
        }
        guard let host = fields["host"], !host.isEmpty else { throw .missing("host") }
        guard let token = fields["token"], !token.isEmpty else { throw .missing("token") }
        guard Machine.isValidToken(token) else { throw .badToken }

        var port = MachineAddress.defaultPort
        if let text = fields["port"] {
            guard let value = MachineAddress.port(text) else { throw .badAddress(.badPort) }
            port = value
        }
        do {
            address = try MachineAddress(host: host, port: port)
        } catch {
            throw .badAddress(error)
        }
        let name = Machine.cleanName(fields["name"] ?? "")
        guard name.count <= Machine.maxNameLength else { throw .badName }
        self.name = name.isEmpty ? address.host : name
        self.token = token
    }
}
