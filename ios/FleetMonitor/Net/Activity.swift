import Foundation

enum Screen: Equatable, Sendable {
    case overview
    case detail(Machine.ID)
    case other
}

struct ActivityPlan: Equatable, Sendable {
    var polls = false
    var streams: Machine.ID?

    static let idle = ActivityPlan()
    static let poll = ActivityPlan(polls: true)
    static func stream(_ id: Machine.ID) -> ActivityPlan { ActivityPlan(streams: id) }

    /// `keepsPolling` is for a layout that shows all machines next to the open one, as the Mac's sidebar does.
    static func plan(sceneIsActive: Bool, screen: Screen, keepsPolling: Bool = false) -> ActivityPlan {
        guard sceneIsActive else { return .idle }
        var plan: ActivityPlan = switch screen {
        case .overview: .poll
        case .detail(let id): .stream(id)
        case .other: .idle
        }
        if keepsPolling { plan.polls = true }
        return plan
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

    func update(sceneIsActive: Bool, screen: Screen, keepsPolling: Bool = false) {
        move(to: .plan(sceneIsActive: sceneIsActive, screen: screen, keepsPolling: keepsPolling))
    }

    func restart() {
        let plan = current
        move(to: .idle)
        move(to: plan)
    }

    private func move(to next: ActivityPlan) {
        let last = current
        guard next != last else { return }
        if last.polls, !next.polls { driver?.stopPolling() }
        if last.streams != nil, last.streams != next.streams { driver?.closeStream() }
        current = next
        if next.polls, !last.polls { driver?.startPolling() }
        if let id = next.streams, id != last.streams { driver?.openStream(id) }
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
