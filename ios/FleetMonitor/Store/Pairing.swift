import Foundation
import Observation

@MainActor
@Observable
final class Pairing: Identifiable {
    enum Phase: Equatable {
        case ready, working, done, cancelled
        case failed(PairingProblem)
    }

    typealias Exchange = @Sendable (PairingLink) async throws(PairingProblem) -> PairingReply

    let link: PairingLink
    let isShared: Bool
    private(set) var phase = Phase.ready
    private(set) var retryAt: Date?

    nonisolated let id = UUID()

    @ObservationIgnored private let exchange: Exchange
    @ObservationIgnored private let isReady: @MainActor () -> Bool
    @ObservationIgnored private let save: @MainActor (PairingReply) -> Bool
    @ObservationIgnored private(set) var task: Task<Void, Never>?

    init(link: PairingLink, isShared: Bool = false, exchange: @escaping Exchange, isReady: @escaping @MainActor () -> Bool,
         save: @escaping @MainActor (PairingReply) -> Bool) {
        self.link = link
        self.isShared = isShared
        self.exchange = exchange
        self.isReady = isReady
        self.save = save
    }

    func start(now: Date = .now) {
        switch phase {
        case .ready: break
        case .failed(let problem) where problem.canTryAgain && (retryAt.map { $0 <= now } ?? true): break
        default: return
        }
        guard isReady() else {
            phase = .failed(.locked)
            return
        }
        phase = .working
        retryAt = nil
        task = Task {
            let result: Result<PairingReply, PairingProblem>
            do throws(PairingProblem) { result = .success(try await exchange(link)) } catch { result = .failure(error) }
            finish(result)
        }
    }

    func cancel() {
        guard phase != .done else { return }
        phase = .cancelled
        task?.cancel()
    }

    private func finish(_ result: Result<PairingReply, PairingProblem>) {
        guard phase == .working else { return }
        switch result {
        case .success(let reply):
            phase = .done
            if !save(reply) { phase = .failed(.notSaved) }
        case .failure(let problem):
            retryAt = problem.waitSeconds.map { Date.now.addingTimeInterval(Double($0)) }
            phase = .failed(problem)
        }
    }
}
