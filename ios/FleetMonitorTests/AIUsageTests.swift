import Foundation
import Testing
@testable import FleetMonitor

struct AIUsageTests {
    private func usage(claudeReadAt: Int, used: Double, points: String, problem: String = "", more: String = "") throws -> AIUsage {
        try .decode(Data("""
        {"v":1,"enabled":true,"new":1,"start":1000000,"end":1010800,"step":600,"accounts":[\(more)
          {"id":"claude-1","provider":"claude","name":"Claude","plan":"Max 5x","readAt":\(claudeReadAt),\(problem)"new":{},
           "windows":[{"id":"five_hour","name":"5-hour","used":\(used),"resetsAt":1009000,"secs":18000,"points":\(points)},
                      {"id":"seven_day_x","name":"Weekly X","partial":true,"used":\(used),"secs":604800}]}]}
        """.utf8))
    }

    private let codex = #"{"id":"codex-1","provider":"codex","name":"Codex","windows":[],"credits":12.5,"spend":{"used":3.5,"limit":20,"currency":"USD"}},"#

    @Test func theSameAccountCountsOnce() throws {
        let desktop = try usage(claudeReadAt: 1_005_000, used: 30, points: "[[1000200,10],[1000800,20]]", more: codex)
        let laptop = try usage(claudeReadAt: 1_005_300, used: 32, points: "[[1000800,25],[1001400,30],[1003200,31]]")
        let accounts = AIAccount.merge([("desktop", desktop), ("laptop", laptop)])
        #expect(accounts.map(\.id) == ["claude-1", "codex-1"])
        let claude = try #require(accounts.first)
        #expect(claude.newest.windows[0].used == 32)
        #expect(claude.machines == ["desktop", "laptop"])
        #expect(claude.tracks.map(\.id) == ["five_hour"])
        #expect(claude.tracks[0].points.map(\.value) == [90, 75, 70, 69])
        #expect(claude.tracks[0].runs.map(\.count) == [3, 1])
        #expect(accounts[1].machines == ["desktop"])
        #expect(accounts[1].newest.credits == 12.5)
        #expect(accounts[1].newest.spend?.text == "$3.50 of $20.00")
    }

    @Test func aWindowThatHasResetShowsNoOldValue() throws {
        let window = try usage(claudeReadAt: 1_005_000, used: 30, points: "[]").accounts[0].windows[0]
        #expect(window.used(at: Date(timeIntervalSince1970: 1_008_000)) == 30)
        #expect(window.resetsIn(at: Date(timeIntervalSince1970: 1_008_000)) == 1000)
        #expect(window.used(at: Date(timeIntervalSince1970: 1_009_000)) == nil)
        #expect(window.resetsIn(at: Date(timeIntervalSince1970: 1_009_000)) == nil)
    }

    @Test func problemsShowOnlyOnceTheValuesAreOld() throws {
        let failed = try usage(claudeReadAt: 1_005_000, used: 30, points: "[]", problem: #""problem":"login_expired","#)
        let account = try #require(AIAccount.merge([("desktop", failed)]).first)
        #expect(account.problemText(at: Date(timeIntervalSince1970: 1_005_600)) == nil)
        #expect(account.problemText(at: Date(timeIntervalSince1970: 1_006_000))?.contains("Claude Code") == true)
    }

    @Test func theOverviewLeavesOutPartialLimitsUntilTheyMatter() throws {
        let now = Date(timeIntervalSince1970: 1_005_000)
        let low = try #require(AIAccount.merge([("desktop", try usage(claudeReadAt: 1_005_000, used: 30, points: "[]"))]).first)
        let high = try #require(AIAccount.merge([("desktop", try usage(claudeReadAt: 1_005_000, used: 85, points: "[]"))]).first)
        #expect(low.summary(at: now).map(\.id) == ["five_hour"])
        #expect(high.summary(at: now).map(\.id) == ["five_hour", "seven_day_x"])
    }

    @MainActor
    @Test func theAIScreenNeitherPollsNorStreams() throws {
        let machine = Machine(name: "box", address: try MachineAddress(parsing: "100.64.0.1"), token: "t")
        let model = FleetModel(vault: MemoryVault([machine]))
        model.path = [.ai]
        #expect(model.screen == .other)
        #expect(model.aiAccounts.isEmpty)
        model.delete([machine.id])
        #expect(model.path == [.ai])
    }
}
