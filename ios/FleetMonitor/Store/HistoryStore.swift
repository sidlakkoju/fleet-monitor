import Foundation
import Observation

@MainActor
@Observable
final class HistoryStore {
    private struct Key: Hashable {
        var machine: Machine.ID
        var range: HistoryRange
    }

    private var loaded: [Key: EnergyHistory] = [:]
    private var problems: [Key: AgentProblem] = [:]

    func history(_ id: Machine.ID, _ range: HistoryRange) -> EnergyHistory? { loaded[Key(machine: id, range: range)] }
    func problem(_ id: Machine.ID, _ range: HistoryRange) -> AgentProblem? { problems[Key(machine: id, range: range)] }

    func load(_ machines: [Machine], _ range: HistoryRange) async {
        let client = AgentClient()
        defer { client.close() }
        await withTaskGroup(of: (Machine.ID, Result<EnergyHistory, AgentProblem>).self) { group in
            for machine in machines {
                group.addTask {
                    do throws(AgentProblem) {
                        return (machine.id, .success(try await client.history(of: machine, range: range)))
                    } catch {
                        return (machine.id, .failure(error))
                    }
                }
            }
            for await (id, result) in group where !Task.isCancelled {
                let key = Key(machine: id, range: range)
                switch result {
                case .success(let history):
                    loaded[key] = history
                    problems[key] = nil
                case .failure(let problem): problems[key] = problem
                }
            }
        }
    }
}
