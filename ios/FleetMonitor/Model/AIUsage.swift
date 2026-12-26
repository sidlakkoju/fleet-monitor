import Foundation

/// One agent's answer about the AI plans whose logins it found on its machine.
struct AIUsage: Decodable, Equatable, Sendable {
    var enabled: Bool
    var accounts: [Account]
    var start: Double?
    var end: Double?
    var step: Double?

    struct Account: Decodable, Equatable, Sendable, Identifiable {
        var id: String
        var provider: String
        var name: String
        var plan: String?
        var readAt: Double?
        var problem: String?
        var windows: [Window]
        var credits: Double?
        var spend: Spend?
    }

    struct Window: Decodable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var partial: Bool?
        var used: Double
        var resetsAt: Double?
        var points: [[Double]]?

        /// Nil once the limit has reset, because the percentage was read before that.
        func used(at now: Date) -> Double? {
            if let resetsAt, resetsAt <= now.timeIntervalSince1970 { return nil }
            return used
        }

        func left(at now: Date) -> Double? { used(at: now).map { min(max(100 - $0, 0), 100) } }

        func resetsIn(at now: Date) -> Double? {
            resetsAt.map { $0 - now.timeIntervalSince1970 }.flatMap { $0 > 0 ? $0 : nil }
        }
    }

    struct Spend: Decodable, Equatable, Sendable {
        var used: Double
        var limit: Double?
        var currency: String?

        var text: String {
            let amounts = [used, limit].compactMap { $0 }.map { currency == nil || currency == "USD" ? Units.money($0) : Units.fixed($0, 2) + " \(currency!)" }
            return amounts.joined(separator: " of ")
        }
    }

    static func decode(_ data: Data) throws -> AIUsage { try JSONDecoder().decode(AIUsage.self, from: data) }
}

/// One account, put together from every machine that is signed in to it.
struct AIAccount: Identifiable, Equatable, Sendable {
    var newest: AIUsage.Account
    var machines: [String]
    var tracks: [HistoryTrack] = []

    var id: String { newest.id }

    static let freshFor = 15.0 * 60 // the agent reads every 5 minutes

    func isStale(at now: Date) -> Bool { now.timeIntervalSince1970 - (newest.readAt ?? 0) > Self.freshFor }

    /// Why the values are old. A failed try right after a good one is no news.
    func problemText(at now: Date) -> String? {
        guard let problem = newest.problem, isStale(at: now) else { return nil }
        let tool = ["claude": "Claude Code", "codex": "Codex", "grok": "Grok Build"][newest.provider] ?? newest.name
        return switch problem {
        case "login_expired": "The login has expired. \(tool) renews it the next time it runs."
        case "refused": "\(newest.name) refused to answer. Signing in to \(tool) again may help."
        case "rate_limited": "Asked too often. The agent will try again later."
        case "unreachable": "The agent could not reach \(newest.name)."
        case "keychain": "macOS did not let the agent read the login from the Keychain."
        case "unreadable": "The answer was not understood. Update fleet-agent."
        default: "The usage could not be read."
        }
    }

    /// The windows for the overview: those for the whole plan, and others that are nearly used up.
    func summary(at now: Date) -> [AIUsage.Window] {
        newest.windows.filter { $0.partial != true || ($0.used(at: now) ?? 0) >= 80 }
    }

    /// The same account on several machines counts once. Its limits are shared,
    /// so the newest reading holds for all, and the logs fill each other's gaps.
    static func merge(_ answers: [(machine: String, usage: AIUsage)]) -> [AIAccount] {
        var found: [String: [(machine: String, usage: AIUsage, account: AIUsage.Account)]] = [:]
        var order: [String] = []
        for answer in answers {
            for account in answer.usage.accounts {
                if found[account.id] == nil { order.append(account.id) }
                found[account.id, default: []].append((answer.machine, answer.usage, account))
            }
        }
        let merged = order.compactMap { id -> AIAccount? in
            guard let copies = found[id], let newest = copies.max(by: { ($0.account.readAt ?? 0) < ($1.account.readAt ?? 0) })?.account else { return nil }
            let tracks = newest.windows.map { window in
                var values: [Double: (end: Double, used: Double)] = [:]
                for copy in copies {
                    guard let step = copy.usage.step, let points = copy.account.windows.first(where: { $0.id == window.id })?.points else { continue }
                    for point in points where point.count == 2 {
                        values[point[0]] = (point[0] + step, max(values[point[0]]?.used ?? 0, point[1]))
                    }
                }
                return HistoryTrack(id: window.id, name: window.name, points: values.sorted { $0.key < $1.key }.map { start, value in
                    HistoryTrack.Point(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: value.end), value: min(max(100 - value.used, 0), 100))
                })
            }
            return AIAccount(newest: newest, machines: copies.map(\.machine), tracks: tracks.filter { !$0.points.isEmpty })
        }
        let providers = ["claude", "codex", "grok"]
        func rank(_ account: AIAccount) -> Int { providers.firstIndex(of: account.newest.provider) ?? providers.count }
        return merged.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }
}
