import Foundation

struct Machine: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var address: MachineAddress
    var token: String

    static let localID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1))
    var isLocal: Bool { id == Self.localID }

    static let maxNameLength = 40
    static let maxTokenLength = 512

    static func cleanName(_ raw: String) -> String {
        let visible = raw.unicodeScalars.filter { !hidden.contains($0) }
        return String(String.UnicodeScalarView(visible)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isValidToken(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= maxTokenLength && token.utf8.allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }

    private static let hidden = CharacterSet.controlCharacters.union(.illegalCharacters).union(.newlines)
}

struct MachineAddress: Codable, Equatable, Sendable {
    static let defaultPort = 9977

    let host: String
    let port: Int

    enum Problem: Error, Equatable {
        case empty, malformed, badPort, notTailnet

        var text: String {
            switch self {
            case .empty: "Enter an address."
            case .malformed: "This is not a valid IPv4 address or machine name."
            case .badPort: "The port must be between 1 and 65535."
            case .notTailnet: "Use a Tailscale address: 100.x.y.z, a machine name, or a name ending in .ts.net."
            }
        }
    }

    init(host rawHost: String, port: Int = defaultPort) throws(Problem) {
        var host = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        guard !host.isEmpty else { throw .empty }
        guard host.utf8.count <= 253 else { throw .malformed }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard labels.allSatisfy(Self.isLabel) else { throw .malformed }
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
            let octets = labels.compactMap(UInt8.init)
            guard labels.count == 4, octets.count == 4, zip(labels, octets).allSatisfy({ $0 == String($1) }) else { throw .malformed }
            guard Self.isAllowed(octets) else { throw .notTailnet }
        } else if labels.count > 1 {
            guard host.hasSuffix(".ts.net"), labels.count > 2 else { throw .notTailnet }
        }
        guard (1...65535).contains(port) else { throw .badPort }
        self.host = host
        self.port = port
    }

    init(parsing text: String) throws(Problem) {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        switch parts.count {
        case 0: throw .empty
        case 1: try self.init(host: String(parts[0]))
        case 2:
            guard let port = Self.port(String(parts[1])) else { throw .badPort }
            try self.init(host: String(parts[0]), port: port)
        default: throw .malformed
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(host: c.decode(String.self, forKey: .host), port: c.decode(Int.self, forKey: .port))
    }

    enum CodingKeys: String, CodingKey { case host, port }

    static func port(_ text: String) -> Int? {
        guard !text.isEmpty, text.utf8.count <= 5, text.utf8.allSatisfy({ (0x30...0x39).contains($0) }), let value = Int(text),
              (1...65535).contains(value) else { return nil }
        return value
    }

    var text: String { port == Self.defaultPort ? host : "\(host):\(port)" }
    var fullText: String { "\(host):\(port)" }

    func url(scheme: String, path: String, query: [URLQueryItem] = []) -> URL {
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.port = port
        parts.path = path
        if !query.isEmpty { parts.queryItems = query }
        return parts.url!
    }

    private static func isLabel(_ label: String) -> Bool {
        (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
            && label.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) || $0 == 0x2D }
    }

    private static func isAllowed(_ octets: [UInt8]) -> Bool {
        if octets[0] == 100, (64...127).contains(octets[1]) { return true }
        #if DEBUG
        return octets == [127, 0, 0, 1]
        #else
        return false
        #endif
    }
}
