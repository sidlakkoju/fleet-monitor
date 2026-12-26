import Foundation

struct PairingLink: Equatable, Sendable {
    var name: String?
    var address: MachineAddress
    var code: String

    static let maxCodeLength = 64

    enum Problem: Error, Equatable {
        case notALink, missing(String), repeated(String), badName, badCode, badAddress(MachineAddress.Problem)

        var text: String {
            switch self {
            case .notALink: "This is not a complete setup code."
            case .missing(let field): "The setup code is incomplete. It has no \(field)."
            case .repeated(let field): "The setup code has more than one \(field)."
            case .badName: "The name in the setup code is too long."
            case .badCode: "The setup code has characters that do not belong there."
            case .badAddress(let problem): "The address in the setup code is not valid. \(problem.text)"
            }
        }
    }

    init(name: String?, address: MachineAddress, code: String) {
        self.name = name
        self.address = address
        self.code = code
    }

    init(_ text: String) throws(Problem) {
        guard text.utf8.count <= MachineLink.maxLength,
              let parts = URLComponents(string: text),
              parts.scheme?.lowercased() == "fleety",
              parts.host?.lowercased() == "pair",
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/"
        else { throw .notALink }

        var fields: [String: String] = [:]
        for item in parts.queryItems ?? [] where ["name", "host", "port", "code"].contains(item.name) {
            guard fields[item.name] == nil else { throw .repeated(item.name) }
            fields[item.name] = item.value ?? ""
        }
        guard let host = fields["host"], !host.isEmpty else { throw .missing("host") }
        guard let code = fields["code"], !code.isEmpty else { throw .missing("code") }
        guard Self.isValidCode(code) else { throw .badCode }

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
        self.name = name.isEmpty ? nil : name
        self.code = code
    }

    var displayName: String { name ?? address.host }

    var text: String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let link = "fleety://pair?host=\(address.host)&port=\(address.port)&code=\(code)"
        return link + (name?.addingPercentEncoding(withAllowedCharacters: plain).map { "&name=\($0)" } ?? "")
    }

    static func isValidCode(_ code: String) -> Bool {
        (1...maxCodeLength).contains(code.utf8.count)
            && code.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x7A).contains($0) }
    }
}

enum SetupLink: Equatable, Sendable {
    case pair(PairingLink)
    case add(MachineLink)

    enum Problem: Error, Equatable {
        case nothing, tooLong, several, broken(String)

        var text: String {
            switch self {
            case .nothing: "There is no setup code here. It starts with fleety://pair"
            case .tooLong: "This text is too long. Copy only the setup code."
            case .several: "There are several different setup codes here. Copy only the newest one."
            case .broken(let detail): detail
            }
        }
    }

    static let maxTextLength = 16_384

    init(in text: String) throws(Problem) {
        guard text.utf8.count <= Self.maxTextLength else { throw .tooLong }
        var found: [Result<SetupLink, Problem>] = []
        for candidate in LinkFinder.candidates(in: text) {
            let result = Self.parse(candidate)
            if !found.contains(result) { found.append(result) }
        }
        guard let first = found.first else { throw .nothing }
        guard found.count == 1 else { throw .several }
        self = try first.get()
    }

    private static func parse(_ text: String) -> Result<SetupLink, Problem> {
        if text.lowercased().hasPrefix("fleety:") {
            do { return .success(.pair(try PairingLink(text))) } catch { return .failure(.broken(error.text)) }
        }
        do { return .success(.add(try MachineLink(text))) } catch { return .failure(.broken(error.text)) }
    }
}

enum LinkFinder {
    private static let schemes = ["fleety://", "fleetmonitor://"]
    private static let usualCodeLength = 16
    private static let invisible: Set<Unicode.Scalar> = ["\u{00AD}", "\u{200B}", "\u{200C}", "\u{200D}", "\u{2060}", "\u{FEFF}"]

    static func candidates(in raw: String) -> [String] {
        var clean = String.UnicodeScalarView()
        clean.append(contentsOf: raw.unicodeScalars.filter { !invisible.contains($0) })
        let text = String(clean).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "&amp;", with: "&")

        var starts: [String.Index] = []
        for scheme in schemes {
            var from = text.startIndex
            while let range = text.range(of: scheme, options: .caseInsensitive, range: from..<text.endIndex) {
                starts.append(range.lowerBound)
                from = range.upperBound
            }
        }
        starts.sort()
        return starts.enumerated().compactMap { index, start in
            let end = index + 1 < starts.count ? starts[index + 1] : text.endIndex
            let link = link(in: text[start..<end])
            return schemes.contains(link.lowercased()) ? nil : link
        }
    }

    private static func link(in text: Substring) -> String {
        var rest = text
        var link = takeToken(&rest)
        while let next = continuation(of: link, in: rest) {
            link += next.token
            rest = next.rest
        }
        while let last = link.last, ".:?&,".contains(last) { link.removeLast() }
        return link
    }

    private static func continuation(of link: String, in text: Substring) -> (token: String, rest: Substring)? {
        let gap = text.prefix { $0.isWhitespace }
        let breaks = gap.count(where: \.isNewline)
        guard !gap.isEmpty, breaks <= 1 else { return nil }
        var rest = text[gap.endIndex...]
        if breaks == 1 { rest = rest.drop { $0 == ">" || $0 == " " } }
        let token = takeToken(&rest)
        guard !token.isEmpty else { return nil }
        if token.contains("="), token.contains("&") || link.last == "&" || link.last == "?" { return (token, rest) }
        guard breaks == 1 else { return nil }
        if !link.contains("code="), !link.contains("token=") { return (token, rest) }
        let isAlone = rest.first.map(\.isNewline) ?? true
        let open = link.split(separator: "&").last ?? ""
        if isAlone, open.hasPrefix("code="), PairingLink.isValidCode(token), open.count - 5 + token.count <= usualCodeLength { return (token, rest) }
        return nil
    }

    private static func takeToken(_ text: inout Substring) -> String {
        let token = text.prefix { $0.isLetter || $0.isNumber || "-_.~%&=?/:+#@".contains($0) }
        text = text[token.endIndex...]
        return String(token)
    }
}
