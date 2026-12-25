import Foundation

struct ProcessOrder: Equatable, Sendable {
    enum Key: Equatable, Sendable { case cpu, memory }

    static let hold = 3.0
    private static let smoothing = 0.4

    private(set) var rows: [Sample.Process] = []
    private var key: Key?
    private var averages: [Int: Double] = [:]
    private var sortedAt = -Double.infinity

    mutating func update(_ latest: [Sample.Process], by key: Key, at now: Double) {
        let byPID = Dictionary(latest.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        averages = byPID.mapValues { process in
            averages[process.pid].map { $0 + (process.cpu - $0) * Self.smoothing } ?? process.cpu
        }
        if key != self.key || now - sortedAt >= Self.hold || now < sortedAt {
            rows = byPID.values.sorted { a, b in
                let (x, y) = key == .cpu ? (averages[a.pid] ?? 0, averages[b.pid] ?? 0) : (a.mem, b.mem)
                return x == y ? a.pid < b.pid : x > y
            }
            self.key = key
            sortedAt = now
            return
        }
        let shown = Set(rows.map(\.pid))
        rows = rows.compactMap { byPID[$0.pid] }
            + latest.filter { !shown.contains($0.pid) }.sorted { $0.cpu > $1.cpu }
    }

    func filtered(_ text: String) -> [Sample.Process] {
        let needle = text.trimmingCharacters(in: .whitespaces)
        return needle.isEmpty ? rows : rows.filter { $0.name.localizedCaseInsensitiveContains(needle) }
    }
}
