import Foundation
import Testing
@testable import FleetMonitor

struct ShareLinkTests {
    @Test(arguments: ["desktop", "Alex's Mac & co", "a+b = c", "Büro (2)", "50% #1"])
    func theLinkSurvivesPasting(name: String) throws {
        let link = PairingLink(name: name, address: try MachineAddress(host: "100.64.0.2", port: 9000), code: "abc234")
        #expect(try PairingLink(link.text) == link)
        #expect(try SetupLink(in: "Here: \(link.text)\n") == .pair(link))
    }

    @Test func statusCodes() throws {
        let machine = Machine(name: "pc", address: try MachineAddress(host: "pc"), token: "t")
        try AgentClient.check(200, of: machine)
        for (status, problem) in [(404, ShareProblem.oldAgent("pc")), (409, .noApp("pc")), (429, .full("pc")), (401, .machine("pc", .badToken))] {
            #expect(throws: problem) { try AgentClient.check(status, of: machine) }
        }
    }
}

@MainActor
struct ShareModelTests {
    private func model() throws -> FleetModel {
        let machines = try ["pc", "mac"].map { Machine(name: $0, address: try MachineAddress(host: $0), token: "t") }
        return FleetModel(vault: MemoryVault(machines), exchange: { _ throws(PairingProblem) in PairingReply(name: "nas", token: "secret") })
    }

    @Test func aMachineIsNotSharedWithItself() throws {
        let model = try model()
        #expect(model.shareTargets(for: model.machines[0].machine).map(\.name) == ["mac"])
    }

    @Test func aSharedMachineIsAddedOnlyAfterTheTap() async throws {
        let model = try model()
        model.receive(PairingLink(name: "nas", address: try MachineAddress(host: "nas"), code: "abc"))
        guard case .pair(let pairing) = model.sheet else {
            Issue.record("no question")
            return
        }
        #expect(pairing.isShared)
        #expect(model.machines.count == 2)
        pairing.start()
        await pairing.task?.value
        #expect(model.machines.last?.machine.token == "secret")
        #expect(model.sheet == nil)
    }
}

#if os(macOS)
struct ShareInboxTests {
    private let inbox = ShareInbox(folder: .temporaryDirectory.appending(path: UUID().uuidString))

    private func put(_ link: String, _ name: String = "a.json", expires: Double = 1000) throws {
        try Data(#"{"link":"\#(link)","expires":\#(Int(expires))}"#.utf8).write(to: inbox.folder.appending(path: name))
    }

    @Test func eachOfferIsReadOnce() throws {
        inbox.open()
        defer { try? FileManager.default.removeItem(at: inbox.folder) }
        try put("fleety://pair?host=100.64.0.2&code=abc&name=pc")
        #expect(inbox.take(now: Date(timeIntervalSince1970: 999))?.name == "pc")
        #expect(inbox.take(now: Date(timeIntervalSince1970: 999)) == nil)
    }

    @Test func oldAndBrokenOffersAreDropped() throws {
        inbox.open()
        defer { try? FileManager.default.removeItem(at: inbox.folder) }
        try put("fleety://pair?host=100.64.0.2&code=abc")
        try put("fleety://pair?host=evil.com&code=abc", "b.json", expires: 9000)
        #expect(inbox.take(now: Date(timeIntervalSince1970: 1000)) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.folder.path).isEmpty)
    }

    @Test func noFolderIsMadeWithoutAnAgent() {
        let lonely = ShareInbox(folder: inbox.folder.appending(path: "inbox"))
        lonely.open()
        #expect(!FileManager.default.fileExists(atPath: lonely.folder.path))
    }
}
#endif
