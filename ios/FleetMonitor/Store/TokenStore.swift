import Foundation
import Observation

@MainActor
@Observable
final class TokenStore {
    private struct Key: Hashable {
        var machine: Machine.ID
        var range: HistoryRange
    }

    private var loaded: [Key: TokenUsage] = [:]
    private(set) var problems: [Machine.ID: AgentProblem] = [:]

    func usage(on machines: [Machine], range: HistoryRange) -> TokenUsage? {
        TokenUsage.merge(machines.compactMap { loaded[Key(machine: $0.id, range: range)] })
    }

    func load(_ machines: [Machine], range: HistoryRange) async {
        let client = AgentClient()
        defer { client.close() }
        await withTaskGroup(of: (Machine.ID, Result<TokenUsage, AgentProblem>).self) { group in
            for machine in machines {
                group.addTask {
                    do throws(AgentProblem) {
                        return (machine.id, .success(try await client.tokens(of: machine, range: range)))
                    } catch {
                        return (machine.id, .failure(error))
                    }
                }
            }
            for await (id, result) in group where !Task.isCancelled {
                switch result {
                case .success(let usage):
                    loaded[Key(machine: id, range: range)] = usage
                    problems[id] = nil
                case .failure(let problem): problems[id] = problem
                }
            }
        }
    }
}
