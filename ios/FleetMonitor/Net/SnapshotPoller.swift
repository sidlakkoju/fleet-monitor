import Foundation

@MainActor
final class SnapshotPoller {
    private let interval: Duration
    private let fetch: @MainActor () async -> Bool
    private var backoff = Backoff(base: 5, limit: 30)
    private var loop: Task<Void, Never>?
    private var nap: Task<Void, Never>?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(interval: Duration = .seconds(3), fetch: @escaping @MainActor () async -> Bool) {
        self.interval = interval
        self.fetch = fetch
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.step(), !Task.isCancelled else { return }
                let nap = Task<Void, Never> { try? await Task.sleep(for: pause) }
                self?.nap = nap
                await nap.value
            }
        }
    }

    func stop() {
        loop?.cancel()
        nap?.cancel()
        loop = nil
        nap = nil
        release()
    }

    func refresh() async {
        guard loop != nil else { return }
        backoff.reset()
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            nap?.cancel()
        }
    }

    private func step() async -> Duration {
        let clock = ContinuousClock()
        let began = clock.now
        let succeeded = await fetch()
        release()
        if succeeded {
            backoff.reset()
            return max(interval - (clock.now - began), .milliseconds(500))
        }
        return .seconds(backoff.fail())
    }

    private func release() {
        let ready = waiting
        waiting = []
        ready.forEach { $0.resume() }
    }
}
