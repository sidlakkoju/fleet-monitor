#if os(macOS)
import Foundation
import Testing
@testable import FleetMonitor

@MainActor
struct MacNavigationTests {
    @Test func placeAndHistoryAreTwoSidesOfThePath() throws {
        let machine = Machine(name: "box", address: try MachineAddress(host: "box"), token: "t")
        let model = FleetModel(vault: MemoryVault([machine]), showsSidebar: true)
        #expect(model.place == .all)
        model.showsHistory = true
        #expect(model.path == [.history(nil)])
        model.place = .machine(machine.id)
        #expect(model.path == [.history(machine.id)])
        #expect(model.screen == .other)
        model.showsHistory = false
        #expect(model.path == [.detail(machine.id)])
        #expect(model.screen == .detail(machine.id))
        model.place = .ai
        #expect(model.path == [.ai] && model.place == .ai && model.screen == .other)
        model.showsHistory = true
        #expect(model.path == [.history(nil)])
        model.place = .machine(machine.id)
        model.delete([machine.id])
        #expect(model.place == .all)
    }
}
#endif
