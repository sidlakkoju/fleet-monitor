#if DEBUG
import Foundation

struct DebugLaunch {
    var machines: [Machine]?
    var route: String?
    var section: String?
    var setup: String?
    var inbox: String?

    static let current = DebugLaunch(environment: ProcessInfo.processInfo.environment, arguments: ProcessInfo.processInfo.arguments)

    init(environment: [String: String], arguments: [String]) {
        func value(_ key: String) -> String? {
            if let at = arguments.firstIndex(of: "-" + key), at + 1 < arguments.count { return arguments[at + 1] }
            if let pair = arguments.first(where: { $0.hasPrefix(key + "=") }) { return String(pair.dropFirst(key.count + 1)) }
            return environment[key]
        }
        machines = value("FLEET_DEBUG_MACHINES").map(Self.parse)
        route = value("FLEET_DEBUG_ROUTE")
        section = value("FLEET_DEBUG_SECTION")
        setup = value("FLEET_DEBUG_SETUP")
        inbox = value("FLEET_DEBUG_INBOX")
    }

    private static func parse(_ json: String) -> [Machine] {
        struct Entry: Decodable {
            var name: String
            var host: String
            var port: Int?
            var token: String
        }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: Data(json.utf8)) else { return [] }
        return entries.compactMap { entry in
            guard let address = try? MachineAddress(host: entry.host, port: entry.port ?? MachineAddress.defaultPort) else { return nil }
            return Machine(name: entry.name, address: address, token: entry.token)
        }
    }

    @MainActor
    func apply(to model: FleetModel) {
        guard let route else { return }
        let parts = route.split(separator: ":", maxSplits: 1).map(String.init)
        let target = parts.count > 1 ? parts[1] : ""
        let machine = model.devices.first { $0.machine.name == target }
        switch parts.first {
        case "detail": if let machine { model.path = [.detail(machine.id)] }
        case "history", "energy": model.path = [.history(machine?.id)]
        case "ai": model.path = [.ai]
        case "settings": model.sheet = .settings(nil)
        case "add": model.sheet = .settings(.add)
        case "paste": model.sheet = .settings(.paste)
        case "scan": model.sheet = .settings(.scan)
        case "edit": if let machine { model.sheet = .settings(.edit(machine.id)) }
        case "share": if let machine { model.sheet = .settings(.share(machine.id)) }
        case "link": if let url = URL(string: target) { model.open(url) }
        default: break
        }
    }
}

final class MemoryVault: MachineVault, @unchecked Sendable {
    private let lock = NSLock()
    private var machines: [Machine]

    init(_ machines: [Machine]) { self.machines = machines }

    func load() throws -> [Machine] { lock.withLock { machines } }
    func save(_ machines: [Machine]) throws { lock.withLock { self.machines = machines } }
}
#endif
