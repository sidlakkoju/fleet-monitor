import Foundation
import Testing
@testable import FleetMonitor

@MainActor
struct LocalTests {
    private struct Fake: LocalSource {
        var name = "my-mac"
        var own: Set<String> = ["my-mac", "100.64.0.7"]
        func hosts() -> Set<String> { own }
        func sample(detail: Bool) async throws(AgentProblem) -> Sample {
            Sample(version: 1, time: .now, detail: detail, host: .init(name: name, os: "darwin", osName: "macOS", kernel: "", cpuModel: "", uptime: 1, agent: ""),
                   cpu: .init(total: 12, cores: [12], load: []),
                   mem: .init(total: 2, used: 1, available: 1, cached: 0, swapTotal: 0, swapUsed: 0),
                   disks: [], diskIO: [], net: [], gpus: [], temps: [], fans: [])
        }
    }

    private func model(_ vault: MemoryVault) -> FleetModel { FleetModel(vault: vault, showsSidebar: true, localSource: Fake()) }

    private func wait(for condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func showsWithoutSetupAndIsNotSaved() async throws {
        let vault = MemoryVault([])
        let model = model(vault)
        #expect(model.devices.map(\.machine.name) == ["my-mac"])
        #expect(model.machines.isEmpty)
        model.sceneIsActive = true
        await wait { model.local?.isOnline == true }
        #expect(model.local?.sample?.cpu.total == 12)
        model.path = [.detail(Machine.localID)]
        await wait { model.local?.live != nil }
        #expect(model.local?.live?.detail == true)
        model.sceneIsActive = false
        model.put(Machine(name: "box", address: try MachineAddress(host: "box"), token: "t"))
        #expect(try vault.load().map(\.name) == ["box"])
        #expect(model.devices.map(\.machine.name) == ["my-mac", "box"])
    }

    @Test(arguments: ["100.64.0.7", "my-mac", "my-mac.tail1234.ts.net"]) func itsAgentTakesItsPlace(host: String) throws {
        let model = model(MemoryVault([]))
        let agent = Machine(name: "agent", address: try MachineAddress(host: host), token: "t")
        model.put(agent)
        #expect(model.devices.map(\.machine.name) == ["agent"])
        model.delete([agent.id])
        #expect(model.devices.map(\.machine.name) == ["my-mac"])
    }

    @Test func aSilentAgentHereIsNotOffline() async throws {
        let here = Machine(name: "agent", address: try MachineAddress(host: "127.0.0.1", port: 9), token: "t")
        let there = Machine(name: "box", address: try MachineAddress(host: "100.64.0.9", port: 9), token: "t")
        let model = FleetModel(vault: MemoryVault([here, there]), showsSidebar: true, localSource: Fake(own: ["127.0.0.1"]))
        model.sceneIsActive = true
        await wait { model.machines[0].isOnline }
        #expect(model.machines[0].isOnline && model.machines[0].isReadDirectly)
        model.path = [.detail(here.id)]
        await wait { model.machines[0].live != nil }
        #expect(model.machines[0].live?.detail == true && model.machines[0].problem == nil)
        #expect(!model.machines[1].isOnline)
        model.sceneIsActive = false
    }

    @Test func otherMachinesDoNotHideIt() throws {
        let model = model(MemoryVault([Machine(name: "other", address: try MachineAddress(host: "my-mac-2.tail1234.ts.net"), token: "t")]))
        #expect(model.devices.count == 2)
    }

    #if os(macOS)
    @Test func hasNoEnergyPage() throws {
        let model = model(MemoryVault([Machine(name: "box", address: try MachineAddress(host: "box"), token: "t")]))
        model.showsEnergy = true
        #expect(model.path == [.history(nil)])
        model.place = .machine(Machine.localID)
        #expect(model.path == [.detail(Machine.localID)])
        model.showsEnergy = true
        #expect(model.path == [.detail(Machine.localID)])
    }

    @Test func readsThisMac() async throws {
        let mac = LocalMac()
        let sample = try await mac.sample(detail: true)
        #expect(sample.cpu.cores.count == ProcessInfo.processInfo.processorCount)
        #expect((0...100).contains(sample.cpu.total))
        #expect(sample.mem.total == Double(ProcessInfo.processInfo.physicalMemory))
        #expect(sample.mem.used > 0 && sample.mem.used <= sample.mem.total)
        #expect(sample.disks.contains { $0.mount == "/" && $0.total > 0 })
        #expect(sample.host.uptime > 0 && !sample.host.cpuModel.isEmpty)
        #expect(mac.hosts().contains("127.0.0.1"))
    }
    #endif
}
