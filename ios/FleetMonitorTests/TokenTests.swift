import Foundation
import Testing
@testable import FleetMonitor

struct TokenTests {
    private func usage(_ providers: String, enabled: Bool = true, scanning: Bool = false) throws -> TokenUsage {
        try .decode(Data(#"{"v":1,"new":1,"enabled":\#(enabled),"scanning":\#(scanning),"start":1000,"end":4000,"providers":[\#(providers)]}"#.utf8))
    }

    private func provider(_ id: String, _ model: String, bar: Int, _ output: Int) -> String {
        let counts = #""input":1,"cacheRead":2,"cacheWrite":3,"output":\#(output)"#
        return #"{"id":"\#(id)","name":"\#(id)","total":{\#(counts)},"models":[{"name":"\#(model)","tokens":\#(output + 6)}],"bars":[{"t":\#(bar),"end":\#(bar + 1000),\#(counts)}]}"#
    }

    @Test func machinesAddUp() throws {
        let desktop = try usage(provider("codex", "gpt", bar: 1000, 4) + "," + provider("claude", "opus", bar: 2000, 4))
        let laptop = try usage(provider("claude", "opus", bar: 2000, 10) , scanning: true)
        let off = try usage("", enabled: false)
        let merged = try #require(TokenUsage.merge([off, desktop, laptop]))
        #expect(merged.providers.map(\.id) == ["claude", "codex"])
        #expect(merged.scanning)
        #expect(merged.total.all == 36)
        let claude = merged.providers[0]
        #expect(claude.total == .init(input: 2, cacheRead: 4, cacheWrite: 6, output: 14))
        #expect(claude.models == [.init(name: "opus", tokens: 26)])
        #expect(claude.bars.count == 1 && claude.bars[0].counts.all == 26)
        #expect(claude.bar(at: Date(timeIntervalSince1970: 2999))?.t == 2000)
        #expect(claude.bar(at: Date(timeIntervalSince1970: 3000)) == nil)
        #expect(TokenUsage.merge([off]) == nil)
    }

    @Test func providersComeFromLimitsAndTokens() throws {
        let limits = try AIUsage.decode(Data(#"{"v":1,"enabled":true,"accounts":[{"id":"c","provider":"codex","name":"Codex","windows":[]}]}"#.utf8))
        let all = AIProvider.all(AIAccount.merge([("box", limits)]), try usage(provider("claude", "opus", bar: 1000, 1)))
        #expect(all.map(\.id) == ["claude", "codex"])
        #expect(all[0].accounts.isEmpty && all[0].tokens != nil)
        #expect(all[1].accounts.count == 1 && all[1].tokens == nil)
    }

    @Test(arguments: [(0, "0"), (950, "950"), (999.6, "1K"), (12_345, "12.3K"), (12_000, "12K"), (4_560_000, "4.56M"), (100_000_000, "100M"), (999_600_000, "1B"), (1_240_000_000, "1.24B")] as [(Double, String)])
    func counts(value: Double, text: String) { #expect(Units.tokens(value) == text) }

    @Test func limitsShowWhatIsLeft() throws {
        let window = AIUsage.Window(id: "w", name: "Weekly", used: 38, resetsAt: 1000)
        #expect(window.left(at: Date(timeIntervalSince1970: 0)) == 62)
        #expect(window.left(at: Date(timeIntervalSince1970: 1000)) == nil)
        #expect(AIUsage.Window(id: "w", name: "Weekly", used: 104).left(at: .now) == 0)
    }

    @Test func theLimitAxisStartsWithTheLog() {
        let span = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 100_000)
        func track(_ start: Double) -> HistoryTrack {
            HistoryTrack(id: "a", name: "a", points: [.init(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: start + 600), value: 1)])
        }
        #expect(track(50_000).span(within: span).lowerBound == Date(timeIntervalSince1970: 50_000))
        #expect(track(99_900).span(within: span).lowerBound == Date(timeIntervalSince1970: 96_400))
        #expect(track(0).span(within: span) == span)
    }

    @Test func theSampleCarriesEnergy() throws {
        let json = #"{"v":1,"ts":1000,"host":{"name":"a","os":"linux","osName":"","kernel":"","cpuModel":"","uptime":1,"agent":""},"cpu":{"total":1,"cores":[],"load":[]},"mem":{"total":1,"used":1,"available":0,"cached":0,"swapTotal":0,"swapUsed":0}"#
        #expect(try Sample.decode(Data((json + "}").utf8)).energy == nil)
        let sample = try Sample.decode(Data((json + #","energy":{"watts":84.2,"todayWh":1240.5}}"#).utf8))
        #expect(sample.energy == .init(watts: 84.2, todayWh: 1240.5))
        var history = History()
        history.record(sample)
        #expect(history[.power].latest == 84.2)
    }
}
