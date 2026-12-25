import Foundation

enum Screen: Equatable, Sendable {
    case overview
    case detail(Machine.ID)
    case other
}

enum ActivityPlan: Equatable, Sendable {
    case idle
    case poll
    case stream(Machine.ID)

    static func plan(sceneIsActive: Bool, screen: Screen) -> ActivityPlan {
        guard sceneIsActive else { return .idle }
        switch screen {
        case .overview: return .poll
        case .detail(let id): return .stream(id)
        case .other: return .idle
        }
    }
}

@MainActor
protocol ActivityDriver: AnyObject {
    func startPolling()
    func stopPolling()
    func openStream(_ id: Machine.ID)
    func closeStream()
}

@MainActor
final class Activity {
    private weak var driver: ActivityDriver?
    private(set) var current: ActivityPlan = .idle

    init(driver: ActivityDriver) { self.driver = driver }

    func update(sceneIsActive: Bool, screen: Screen) {
        move(to: .plan(sceneIsActive: sceneIsActive, screen: screen))
    }

    func restart() {
        let plan = current
        move(to: .idle)
        move(to: plan)
    }

    private func move(to next: ActivityPlan) {
        guard next != current else { return }
        switch current {
        case .idle: break
        case .poll: driver?.stopPolling()
        case .stream: driver?.closeStream()
        }
        current = next
        switch next {
        case .idle: break
        case .poll: driver?.startPolling()
        case .stream(let id): driver?.openStream(id)
        }
    }
}

struct Backoff: Equatable, Sendable {
    var base: Double
    var limit: Double
    private(set) var failures = 0

    init(base: Double, limit: Double) {
        self.base = base
        self.limit = limit
    }

    mutating func fail() -> Double {
        defer { failures += 1 }
        return min(base * pow(2, Double(min(failures, 16))), limit)
    }

    mutating func reset() { failures = 0 }
}
