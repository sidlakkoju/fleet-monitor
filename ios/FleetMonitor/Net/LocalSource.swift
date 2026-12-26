protocol LocalSource: Sendable {
    var name: String { get }
    func hosts() -> Set<String>
    func sample(detail: Bool) async throws(AgentProblem) -> Sample
}

extension MachineAddress {
    func isOne(of hosts: Set<String>) -> Bool {
        if hosts.contains(host) { return true }
        guard host.hasSuffix(".ts.net") else { return false }
        return host.split(separator: ".").first.map { hosts.contains(String($0)) } ?? false
    }
}
