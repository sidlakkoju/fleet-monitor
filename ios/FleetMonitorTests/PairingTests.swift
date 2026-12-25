import Foundation
import Testing
@testable import FleetMonitor

private let good = "fleety://pair?host=100.101.102.103&port=9977&code=abcdefgh23456789&name=desktop"

struct PairingLinkTests {
    @Test func completeLink() throws {
        let link = try PairingLink(good)
        #expect(link.name == "desktop")
        #expect(link.address.fullText == "100.101.102.103:9977")
        #expect(link.code == "abcdefgh23456789")
    }

    @Test func nameAndPortAreOptionalAndUnknownItemsIgnored() throws {
        let link = try PairingLink("Fleety://pair/?host=desktop&code=a&later=1&later=2")
        #expect(link.name == nil)
        #expect(link.displayName == "desktop")
        #expect(link.address.port == 9977)
    }

    @Test func hiddenCharactersLeaveTheName() throws {
        #expect(try PairingLink("fleety://pair?host=box&code=a&name=a%0A%E2%80%AEb").name == "ab")
        #expect(try PairingLink("fleety://pair?host=box&code=a&name=%20%0A").name == nil)
    }

    @Test(arguments: [
        ("fleetmonitor://pair?host=box&code=a", PairingLink.Problem.notALink),
        ("fleety://add?host=box&token=a", .notALink),
        ("fleety://pair/x?host=box&code=a", .notALink),
        ("fleety://me@pair?host=box&code=a", .notALink),
        ("fleety://me:pw@pair?host=box&code=a", .notALink),
        ("fleety://pair:80?host=box&code=a", .notALink),
        ("fleety://pair?host=box&code=a#x", .notALink),
        ("fleety://pair", .missing("host")),
        ("fleety://pair?code=a", .missing("host")),
        ("fleety://pair?host=&code=a", .missing("host")),
        ("fleety://pair?host=box", .missing("code")),
        ("fleety://pair?host=box&code=", .missing("code")),
        ("fleety://pair?host=box&host=box&code=a", .repeated("host")),
        ("fleety://pair?host=box&code=a&code=b", .repeated("code")),
        ("fleety://pair?host=box&code=a&port=1&port=1", .repeated("port")),
        ("fleety://pair?host=box&code=a&name=a&name=a", .repeated("name")),
        ("fleety://pair?host=box&code=ABC", .badCode),
        ("fleety://pair?host=box&code=a-b", .badCode),
        ("fleety://pair?host=box&code=a%20b", .badCode),
        ("fleety://pair?host=box&code=%C3%A9", .badCode),
        ("fleety://pair?host=box&code=a&port=0", .badAddress(.badPort)),
        ("fleety://pair?host=box&code=a&port=65536", .badAddress(.badPort)),
        ("fleety://pair?host=evil.com&code=a", .badAddress(.notTailnet)),
        ("fleety://pair?host=100.63.255.255&code=a", .badAddress(.notTailnet)),
        ("fleety://pair?host=192.168.1.1&code=a", .badAddress(.notTailnet)),
        ("fleety://pair?host=box.ts.net.evil.com&code=a", .badAddress(.notTailnet)),
        ("fleety://pair?host=evil.com%2F.ts.net&code=a", .badAddress(.malformed)),
        ("fleety://pair?host=evil.com%23box.ts.net&code=a", .badAddress(.malformed)),
        ("fleety://pair?host=me%40box&code=a", .badAddress(.malformed)),
        ("fleety://pair?host=box%3A80&code=a", .badAddress(.malformed)),
        ("fleety://pair?host=1681291326&code=a", .badAddress(.malformed)),
        ("fleety://pair?host=box&code=a&name=01234567890123456789012345678901234567890", .badName),
    ] as [(String, PairingLink.Problem)])
    func rejects(text: String, problem: PairingLink.Problem) {
        let error = #expect(throws: PairingLink.Problem.self) { try PairingLink(text) }
        #expect(error == problem)
    }

    @Test func lengthLimits() throws {
        #expect(try PairingLink("fleety://pair?host=box&code=" + String(repeating: "a", count: 64)).code.count == 64)
        #expect(throws: PairingLink.Problem.badCode) { try PairingLink("fleety://pair?host=box&code=" + String(repeating: "a", count: 65)) }
        #expect(throws: PairingLink.Problem.notALink) { try PairingLink(good + "&x=" + String(repeating: "a", count: 3000)) }
    }
}

struct SetupLinkTests {
    @Test(arguments: [
        good,
        "  \n\(good)\n\n",
        "\"\(good)\"",
        "“\(good)”",
        "'\(good)'",
        "`\(good)`",
        "```\n\(good)\n```",
        "<\(good)>",
        "\(good).",
        "(\(good)).",
        "**\(good)**",
        "Here is your code: \(good)",
        "Here is your code:\n\(good)\nIt works once, for 10 minutes.",
        "Here is your code:\n\(good)\nThanks",
        "\(good) and\nagain \(good)",
        "[\(good)](\(good))",
        good.replacingOccurrences(of: "fleety", with: "FLEETY"),
        good.replacingOccurrences(of: "&", with: "&amp;"),
        good.replacingOccurrences(of: "&", with: "\u{200B}&"),
        good.replacingOccurrences(of: "&", with: "\n&"),
        good.replacingOccurrences(of: "&", with: "&\r\n"),
        good.replacingOccurrences(of: "&", with: " &"),
        good.replacingOccurrences(of: "&", with: "&\n> "),
        good.replacingOccurrences(of: "118.120", with: "118\n.120"),
        good.replacingOccurrences(of: "?host", with: "?\nhost"),
        good.replacingOccurrences(of: "code", with: "co\nde"),
        good.replacingOccurrences(of: "defgh", with: "de\n  fgh"),
    ])
    func findsTheLinkInMessyText(text: String) throws {
        #expect(try SetupLink(in: text) == .pair(try PairingLink(good)))
    }

    @Test func wrappedCodeAtTheEnd() throws {
        let bare = "fleety://pair?host=box&code=abcdefgh23456789"
        for text in ["fleety://pair?host=box&code=abcdef\ngh23456789", "fleety://pair?host=box&code=\nabcdefgh23456789\n", "\(bare)\nthanks", "\(bare)\n\nbye"] {
            #expect(try SetupLink(in: text) == .pair(try PairingLink(bare)))
        }
    }

    @Test func theScannedStringIsReadTheSameWay() throws {
        #expect(try SetupLink(in: good) == .pair(try PairingLink(good)))
        let old = "fleetmonitor://add?name=a&host=box&token=t"
        #expect(try SetupLink(in: old) == .add(try MachineLink(old)))
    }

    @Test(arguments: [
        ("", SetupLink.Problem.nothing),
        ("hello", .nothing),
        ("It starts with fleety:// they say", .nothing),
        ("https://example.com/?host=box&code=a", .nothing),
        ("\(good)\n\(good.replacingOccurrences(of: "abc", with: "xyz"))", .several),
        ("\(good) fleetmonitor://add?host=box&token=t", .several),
        ("\(good)\(good.replacingOccurrences(of: "abc", with: "xyz"))", .several),
        ("\(good) fleety://pair?host=evil.com&code=a", .several),
        ("code: fleety://pair?host=box", .broken("The setup code is incomplete. It has no code.")),
    ])
    func rejects(text: String, problem: SetupLink.Problem) {
        let error = #expect(throws: SetupLink.Problem.self) { try SetupLink(in: text) }
        #expect(error == problem)
    }

    @Test func veryLongTextIsRefused() {
        #expect(throws: SetupLink.Problem.tooLong) { try SetupLink(in: good + String(repeating: " a", count: 10_000)) }
    }
}

struct PairingReplyTests {
    @Test(arguments: [
        (403, #"{"error":"wrong"}"#, nil, PairingProblem.wrong),
        (410, #"{"error":"expired"}"#, nil, .expired),
        (410, #"{"error":"used"}"#, nil, .used),
        (429, #"{"error":"slow_down"}"#, "37", .slowDown(seconds: 37)),
        (429, "", nil, .slowDown(seconds: 60)),
        (429, "", "-5", .slowDown(seconds: 1)),
        (429, "", "999999999", .slowDown(seconds: 3600)),
        (400, #"{"error":"bad_request"}"#, nil, .refused),
        (415, #"{"error":"bad_request"}"#, nil, .refused),
        (500, #"{"error":"failed"}"#, nil, .failed),
        (401, "unauthorized", nil, .oldAgent),
        (404, "not found", nil, .oldAgent),
        (302, "", nil, .badReply),
        (200, "hello", nil, .badReply),
        (200, #"{"v":1,"name":"a"}"#, nil, .badReply),
        (200, #"{"v":2,"name":"a","token":"t"}"#, nil, .badReply),
        (200, #"{"v":1,"name":"a","token":""}"#, nil, .badReply),
        (200, #"{"v":1,"name":"a","token":"a b"}"#, nil, .badReply),
    ] as [(Int, String, String?, PairingProblem)])
    func failures(status: Int, body: String, retryAfter: String?, problem: PairingProblem) {
        let error = #expect(throws: PairingProblem.self) { try PairingClient.read(Data(body.utf8), status: status, retryAfter: retryAfter) }
        #expect(error == problem)
    }

    @Test func success() throws {
        let reply = try PairingClient.read(Data(#"{"v":1,"name":"desktop","token":"abc","new":[]}"#.utf8), status: 200, retryAfter: nil)
        #expect(reply == PairingReply(name: "desktop", token: "abc"))
    }

    @Test func lostRepliesDifferFromUnsentRequests() {
        #expect(PairingProblem(URLError(.timedOut), wasSent: false) == .unreachable(.noAnswer))
        #expect(PairingProblem(URLError(.timedOut), wasSent: true) == .replyLost)
        #expect(PairingProblem(URLError(.networkConnectionLost), wasSent: true) == .replyLost)
        #expect(PairingProblem(PairingProblem.used, wasSent: true) == .used)
        #expect(PairingProblem.replyLost.needsNewCode && !PairingProblem.replyLost.canTryAgain)
        #expect(PairingProblem.notSaved.needsNewCode && !PairingProblem.notSaved.canTryAgain)
        #expect(!PairingProblem.unreachable(.noAnswer).needsNewCode && PairingProblem.unreachable(.noAnswer).canTryAgain)
    }

    @Test func requestCarriesOnlyTheCode() throws {
        let request = try PairingClient.request(for: PairingLink(good))
        #expect(request.url?.absoluteString == "http://100.101.102.103:9977/v1/pair")
        #expect(request.httpMethod == "POST")
        #expect(request.allHTTPHeaderFields == ["Content-Type": "application/json"])
        #expect(try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data()) == ["code": "abcdefgh23456789"])
    }
}

private final class FailingVault: MachineVault {
    func load() throws -> [Machine] { [] }
    func save(_ machines: [Machine]) throws { throw VaultError(status: errSecDiskFull) }
}

@MainActor
struct PairingFlowTests {
    @MainActor private final class Machinery {
        var calls = 0
        var gate: CheckedContinuation<Void, Never>?
        var isHeld = false

        func answer(_ result: Result<PairingReply, PairingProblem>) async throws(PairingProblem) -> PairingReply {
            calls += 1
            if isHeld { await withCheckedContinuation { gate = $0 } }
            return try result.get()
        }
    }

    private let machinery = Machinery()

    private func model(_ vault: MachineVault, _ result: Result<PairingReply, PairingProblem>) -> FleetModel {
        let machinery = machinery
        return FleetModel(vault: vault, exchange: { (_) async throws(PairingProblem) in try await machinery.answer(result) })
    }

    private func pairing(in model: FleetModel) throws -> Pairing {
        guard case .pair(let pairing) = model.sheet else { throw CancellationError() }
        return pairing
    }

    @Test func nothingIsSentBeforeTheTapAndTwoTapsSendOnce() async throws {
        let vault = MemoryVault([])
        let model = model(vault, .success(PairingReply(name: "desktop", token: "secret")))
        model.open(try #require(URL(string: good)))
        let pairing = try pairing(in: model)
        await Task.yield()
        #expect(machinery.calls == 0)
        #expect(try vault.load().isEmpty)
        pairing.start()
        pairing.start()
        #expect(pairing.phase == .working)
        await pairing.task?.value
        pairing.start()
        #expect(machinery.calls == 1)
        #expect(pairing.phase == .done)
        #expect(model.sheet == nil)
        let saved = try vault.load()
        #expect(saved.map(\.name) == ["desktop"])
        #expect(saved.map(\.token) == ["secret"])
        #expect(saved.map(\.address.fullText) == ["100.101.102.103:9977"])
    }

    @Test func aSavedMachineIsUpdatedAndKeepsItsName() async throws {
        let old = Machine(name: "My PC", address: try MachineAddress(host: "100.101.102.103"), token: "old")
        let other = Machine(name: "other", address: try MachineAddress(host: "other"), token: "x")
        let vault = MemoryVault([old, other])
        let model = model(vault, .success(PairingReply(name: "desktop", token: "new")))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        await pairing.task?.value
        #expect(try vault.load() == [Machine(id: old.id, name: "My PC", address: old.address, token: "new"), other])
    }

    @Test func aWrappedNameIsCompletedByTheAgent() async throws {
        let vault = MemoryVault([])
        let model = model(vault, .success(PairingReply(name: "desktop-tower", token: "t")))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        await pairing.task?.value
        #expect(try vault.load().first?.name == "desktop-tower")
    }

    @Test(arguments: [PairingProblem.expired, .used, .wrong, .oldAgent, .replyLost, .badReply, .slowDown(seconds: 30)])
    func failuresSaveNothingAndDoNotRepeat(problem: PairingProblem) async throws {
        let old = Machine(name: "pc", address: try MachineAddress(host: "100.101.102.103"), token: "old")
        let vault = MemoryVault([old])
        let model = model(vault, .failure(problem))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        await pairing.task?.value
        #expect(pairing.phase == .failed(problem))
        pairing.start()
        #expect(machinery.calls == 1)
        #expect(try vault.load() == [old])
    }

    @Test func unreachableAndSlowDownCanBeTriedAgainByHand() async throws {
        let model = model(MemoryVault([]), .failure(.slowDown(seconds: 30)))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        await pairing.task?.value
        pairing.start(now: .now.addingTimeInterval(29))
        #expect(machinery.calls == 1)
        pairing.start(now: .now.addingTimeInterval(31))
        await pairing.task?.value
        #expect(machinery.calls == 2)
    }

    @Test func aFailedKeychainSaveKeepsNothing() async throws {
        let model = model(FailingVault(), .success(PairingReply(name: "a", token: "t")))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        await pairing.task?.value
        #expect(pairing.phase == .failed(.notSaved))
        #expect(model.machines.isEmpty)
        #expect(model.sheet != nil)
    }

    @Test func aDismissedSheetSavesNothingLater() async throws {
        machinery.isHeld = true
        let vault = MemoryVault([])
        let model = model(vault, .success(PairingReply(name: "a", token: "t")))
        try model.open(text: good)
        let pairing = try pairing(in: model)
        pairing.start()
        while machinery.gate == nil { await Task.yield() }
        model.open(try #require(URL(string: "fleety://pair?host=other&code=a")))
        #expect(try self.pairing(in: model) === pairing)
        model.sheet = nil
        machinery.gate?.resume()
        await pairing.task?.value
        #expect(pairing.phase == .cancelled)
        #expect(try vault.load().isEmpty)
        #expect(model.machines.isEmpty)
        pairing.start()
        #expect(machinery.calls == 1)
    }

    @Test func brokenLinksOpenNoConfirmation() throws {
        let model = model(MemoryVault([]), .failure(.wrong))
        model.open(try #require(URL(string: "fleety://pair?host=evil.com&code=a")))
        guard case .badLink = model.sheet else {
            Issue.record("link was not refused")
            return
        }
    }
}
