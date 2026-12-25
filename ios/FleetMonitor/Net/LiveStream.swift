import Foundation
import Synchronization

@MainActor
final class LiveStream {
    enum Event: Sendable {
        case sample(Sample)
        case dropped(AgentProblem)
    }

    private let machine: Machine
    private let interval: Int
    private let onEvent: @MainActor (Event) -> Void
    private var loop: Task<Void, Never>?
    private var socket: Socket?
    private var backoff = Backoff(base: 1, limit: 30)

    init(machine: Machine, interval: Int, onEvent: @escaping @MainActor (Event) -> Void) {
        self.machine = machine
        self.interval = interval
        self.onEvent = onEvent
    }

    func open() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.connect(), !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(pause))
            }
        }
    }

    func close() {
        loop?.cancel()
        loop = nil
        socket?.close()
        socket = nil
    }

    private func connect() async -> Double {
        let socket = Socket(machine: machine, interval: interval)
        self.socket = socket
        do {
            while true {
                let sample = try await socket.next()
                guard !Task.isCancelled else { return 0 }
                backoff.reset()
                onEvent(.sample(sample))
            }
        } catch {
            socket.close()
            guard !Task.isCancelled else { return 0 }
            onEvent(.dropped(error))
            return backoff.fail()
        }
    }
}

private final class Socket: Sendable {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let patience: Duration
    private let gaveUp = Mutex(false)

    init(machine: Machine, interval: Int) {
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
        var request = AgentClient.request(machine, scheme: "ws", path: "/v1/stream", query: [
            URLQueryItem(name: "detail", value: "1"),
            URLQueryItem(name: "interval", value: String(interval)),
        ])
        request.timeoutInterval = 8
        task = session.webSocketTask(with: request)
        patience = .milliseconds(interval * 4 + 4000)
        task.resume()
    }

    func next() async throws(AgentProblem) -> Sample {
        let watchdog = Task {
            try await Task.sleep(for: patience)
            gaveUp.withLock { $0 = true }
            task.cancel(with: .goingAway, reason: nil)
        }
        defer { watchdog.cancel() }
        do {
            switch try await task.receive() {
            case .string(let text): return try AgentClient.read(Data(text.utf8))
            case .data(let data): return try AgentClient.read(data)
            @unknown default: throw AgentProblem.agent("It sent an unknown message.")
            }
        } catch {
            if gaveUp.withLock({ $0 }) { throw .unreachable(.noAnswer) }
            throw AgentProblem(error, response: task.response)
        }
    }

    func close() {
        task.cancel(with: .goingAway, reason: nil)
        session.finishTasksAndInvalidate()
    }
}
