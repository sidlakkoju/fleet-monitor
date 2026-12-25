import Foundation
import Observation

@MainActor
@Observable
final class AIUsageStore {
    private struct Key: Hashable {
        var machine: Machine.ID
        var range: HistoryRange
    }

    private var latest: [Machine.ID: AIUsage] = [:]
    private var logged: [Key: AIUsage] = [:]
    private(set) var problems: [Machine.ID: AgentProblem] = [:]

    /// With a range, the accounts come with their history, once it is loaded.
    func accounts(on machines: [Machine], range: HistoryRange? = nil) -> [AIAccount] {
        AIAccount.merge(machines.compactMap { machine in
            let usage = range.map { logged[Key(machine: machine.id, range: $0)] } ?? latest[machine.id]
            return usage.map { (machine.name, $0) }
        })
    }

    func span(on machines: [Machine], range: HistoryRange) -> ClosedRange<Date>? {
        let answers = machines.compactMap { logged[Key(machine: $0.id, range: range)] }
        guard let start = answers.compactMap(\.start).min(), let end = answers.compactMap(\.end).max(), start < end else { return nil }
        return Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: end)
    }

    func isLoaded(_ machine: Machine, _ range: HistoryRange) -> Bool {
        logged[Key(machine: machine.id, range: range)] != nil || problems[machine.id] != nil
    }

    func load(_ machines: [Machine], range: HistoryRange? = nil) async {
        let client = AgentClient()
        defer { client.close() }
        await withTaskGroup(of: (Machine.ID, Result<AIUsage, AgentProblem>).self) { group in
            for machine in machines {
                group.addTask {
                    do throws(AgentProblem) {
                        return (machine.id, .success(try await client.aiUsage(of: machine, range: range)))
                    } catch {
                        return (machine.id, .failure(error))
                    }
                }
            }
            for await (id, result) in group where !Task.isCancelled {
                switch result {
                case .success(let usage):
                    latest[id] = usage
                    if let range { logged[Key(machine: id, range: range)] = usage }
                    problems[id] = nil
                case .failure(let problem): problems[id] = problem
                }
            }
        }
    }
}
