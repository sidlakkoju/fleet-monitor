import Foundation
import Testing
@testable import FleetMonitor

struct HistoryTests {
    private let json = """
    {"v":1,"range":"day","start":1000000,"end":1010800,"since":1003600,"new":true,
     "parts":[{"id":"cpu","name":"CPU","source":"RAPL","measured":true},{"id":"rest","name":"Rest","source":"guess","measured":false}],
     "now":{"watts":101.5,"power":"battery"},
     "total":{"t":1000000,"end":1010800,"secs":5400,"cpu":12.5,"cpuMax":90,"mem":40,"gpu":3,
              "power":{"secs":5400,"watts":100,"peak":240,"wh":{"cpu":110,"rest":40}},"battery":{"secs":60,"wh":1.5,"chargeSecs":0}},
     "series":[{"t":1000000,"end":1003600,"secs":10,"cpu":1,"cpuMax":2,"mem":3},
               {"t":1003600,"end":1007200,"secs":10,"cpu":2,"cpuMax":2,"mem":3},
               {"t":1008000,"end":1010800,"secs":10,"cpu":4,"cpuMax":4,"mem":3}],
     "bars":[]}
    """

    private func history() throws -> EnergyHistory { try .decode(Data(json.utf8)) }

    @Test func decodes() throws {
        let history = try history()
        #expect(history.total?.wh == 150)
        #expect(history.now?.stateText == "on battery")
        #expect(history.series[0].power == nil && history.series[0].gpu == nil && history.series[0].wh == 0)
        #expect(history.parts.map(\.measured) == [true, false])
    }

    @Test func anEmptyLogDecodes() throws {
        let empty = try EnergyHistory.decode(Data(#"{"v":1,"range":"day","start":1,"end":2,"parts":[],"series":[],"bars":[]}"#.utf8))
        #expect(empty.total == nil && empty.since == nil)
        #expect(empty.monthlyWh(at: .now) == nil)
    }

    @Test func linesBreakAtGaps() throws {
        let track = HistoryTrack(id: "cpu", name: "CPU", buckets: try history().series) { $0.cpu }
        #expect(track.runs.map(\.count) == [2, 1])
        #expect(track.point(at: Date(timeIntervalSince1970: 1_003_600))?.value == 2)
        #expect(track.point(at: Date(timeIntervalSince1970: 1_007_500)) == nil)
        #expect(track.sum == 7)
        #expect(HistoryTrack(id: "gpu", name: "GPU", buckets: try history().series) { $0.gpu }.points.isEmpty)
    }

    @Test func monthlyRateCountsOnlyLoggedTime() throws {
        let history = try history()
        let rate = try #require(history.monthlyWh(at: Date(timeIntervalSince1970: 1_007_200))) // one hour after the log began
        #expect(abs(rate - 150 * 730.5) < 0.001)
        #expect(history.monthlyWh(at: Date(timeIntervalSince1970: 1_005_000)) == nil)
    }

    @Test func energyAndMoney() {
        #expect(Units.energy(4.21) == "4.2 Wh")
        #expect(Units.energy(842) == "842 Wh")
        #expect(Units.energy(3210) == "3.21 kWh")
        #expect(Units.energy(124_000) == "124 kWh")
        #expect(Units.money(0) == "$0.00")
        #expect(Units.money(0.001) == "<$0.01")
        #expect(Units.money(12.345) == "$12.35" || Units.money(12.345) == "$12.34")
        #expect(Units.money(1234) == "$1234")
    }

    @Test func shares() {
        #expect(Units.share(2810, of: 3326) == "84%")
        #expect(Units.share(516, of: 3326) == "16%")
        #expect(Units.share(5, of: 5) == "100%")
        #expect(Units.share(0, of: 5) == "0%")
        #expect(Units.share(0.001, of: 5) == "<1%")
        #expect(Units.share(0, of: 0) == "–")
    }

    @Test func prices() {
        #expect(Electricity.parse("0.42") == 0.42)
        #expect(Electricity.parse(" 0,42 ") == 0.42)
        for bad in ["", "abc", "-1", "1000", "nan"] { #expect(Electricity.parse(bad) == nil) }
    }

    @MainActor
    @Test func theHistoryScreenNeitherPollsNorStreams() throws {
        let machine = Machine(name: "box", address: try MachineAddress(parsing: "100.64.0.1"), token: "t")
        let model = FleetModel(vault: MemoryVault([machine]))
        model.path = [.history(nil)]
        #expect(model.screen == .other)
        model.path = [.detail(machine.id), .history(machine.id)]
        #expect(model.screen == .other)
        model.delete([machine.id])
        #expect(model.path.isEmpty)
    }
}
