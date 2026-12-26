import Foundation

struct TokenUsage: Decodable, Equatable, Sendable {
    var enabled: Bool
    var scanning: Bool
    var start: Double
    var end: Double
    var providers: [Provider]

    struct Provider: Decodable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var total: Counts
        var models: [Model]
        var bars: [Bar]

        var track: HistoryTrack {
            HistoryTrack(id: id, name: name, points: bars.map {
                HistoryTrack.Point(start: Date(timeIntervalSince1970: $0.t), end: Date(timeIntervalSince1970: $0.end), value: $0.counts.all)
            })
        }

        func bar(at date: Date) -> Bar? { bars.first { $0.t <= date.timeIntervalSince1970 && date.timeIntervalSince1970 < $0.end } }
    }

    struct Model: Decodable, Equatable, Sendable, Identifiable {
        var name: String
        var tokens: Double
        var id: String { name }
    }

    struct Counts: Decodable, Equatable, Sendable {
        var input = 0.0
        var cacheRead = 0.0
        var cacheWrite = 0.0
        var output = 0.0

        var all: Double { input + cacheRead + cacheWrite + output }

        static func + (a: Counts, b: Counts) -> Counts {
            Counts(input: a.input + b.input, cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite, output: a.output + b.output)
        }
    }

    struct Bar: Decodable, Equatable, Sendable {
        var t: Double
        var end: Double
        var counts: Counts

        private enum Keys: String, CodingKey { case t, end }

        init(t: Double, end: Double, counts: Counts) {
            self.t = t
            self.end = end
            self.counts = counts
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            t = try c.decode(Double.self, forKey: .t)
            end = try c.decode(Double.self, forKey: .end)
            counts = try Counts(from: decoder)
        }
    }

    static func decode(_ data: Data) throws -> TokenUsage { try JSONDecoder().decode(TokenUsage.self, from: data) }

    var span: ClosedRange<Date> { Date(timeIntervalSince1970: start)...Date(timeIntervalSince1970: max(end, start + 1)) }
    var total: Counts { providers.reduce(Counts()) { $0 + $1.total } }

    static func merge(_ answers: [TokenUsage]) -> TokenUsage? {
        let answers = answers.filter(\.enabled)
        guard var merged = answers.first else { return nil }
        merged.scanning = answers.contains(where: \.scanning)
        merged.start = answers.map(\.start).min()!
        merged.end = answers.map(\.end).max()!
        var ids: [String] = []
        for provider in answers.flatMap(\.providers) where !ids.contains(provider.id) { ids.append(provider.id) }
        merged.providers = AIProvider.sorted(ids).map { id in
            let copies = answers.flatMap(\.providers).filter { $0.id == id }
            var models: [String: Double] = [:]
            var bars: [Double: Bar] = [:]
            for copy in copies {
                for model in copy.models { models[model.name, default: 0] += model.tokens }
                for bar in copy.bars {
                    bars[bar.t] = Bar(t: bar.t, end: bar.end, counts: (bars[bar.t]?.counts ?? Counts()) + bar.counts)
                }
            }
            return Provider(id: id, name: copies[0].name, total: copies.reduce(Counts()) { $0 + $1.total },
                            models: models.map { Model(name: $0.key, tokens: $0.value) }.sorted { ($1.tokens, $0.name) < ($0.tokens, $1.name) },
                            bars: bars.values.sorted { $0.t < $1.t })
        }
        return merged
    }
}

struct AIProvider: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var accounts: [AIAccount]
    var tokens: TokenUsage.Provider?

    static func sorted(_ ids: [String]) -> [String] {
        let known = ["claude", "codex", "grok"]
        return known.filter(ids.contains) + ids.filter { !known.contains($0) }
    }

    static func all(_ accounts: [AIAccount], _ tokens: TokenUsage?) -> [AIProvider] {
        var ids: [String] = []
        for id in accounts.map(\.newest.provider) + (tokens?.providers.map(\.id) ?? []) where !ids.contains(id) { ids.append(id) }
        return sorted(ids).map { id in
            let accounts = accounts.filter { $0.newest.provider == id }
            let tokens = tokens?.providers.first { $0.id == id }
            return AIProvider(id: id, name: accounts.first?.newest.name ?? tokens?.name ?? id, accounts: accounts, tokens: tokens)
        }
    }
}
