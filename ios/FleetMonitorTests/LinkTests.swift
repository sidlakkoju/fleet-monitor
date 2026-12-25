import Foundation
import Testing
@testable import FleetMonitor

struct LinkTests {
    @Test func completeLink() throws {
        let link = try MachineLink("fleetmonitor://add?name=Living%20room&host=box.tail1234.ts.net&port=1234&token=abc-DEF_123")
        #expect(link.name == "Living room")
        #expect(link.address.host == "box.tail1234.ts.net")
        #expect(link.address.port == 1234)
        #expect(link.token == "abc-DEF_123")
    }

    @Test func nameAndPortAreOptional() throws {
        let link = try MachineLink("FleetMonitor://add/?host=100.101.102.103&token=t&later=1")
        #expect(link.name == "100.101.102.103")
        #expect(link.address.port == 9977)
    }

    @Test func hiddenCharactersLeaveTheName() throws {
        #expect(try MachineLink("fleetmonitor://add?name=a%0A%E2%80%AEb&host=box&token=t").name == "ab")
    }

    @Test(arguments: [
        ("https://add?host=box&token=t", MachineLink.Problem.notALink),
        ("fleetmonitor://remove?host=box&token=t", .notALink),
        ("fleetmonitor://add/x?host=box&token=t", .notALink),
        ("fleetmonitor://me@add?host=box&token=t", .notALink),
        ("fleetmonitor://add#x", .notALink),
        ("hello", .notALink),
        ("", .notALink),
        ("fleetmonitor://add?token=t", .missing("host")),
        ("fleetmonitor://add?host=box", .missing("token")),
        ("fleetmonitor://add?host=box&token=", .missing("token")),
        ("fleetmonitor://add?host=box&host=evil&token=t", .repeated("host")),
        ("fleetmonitor://add?host=box&token=a%0Ab", .badToken),
        ("fleetmonitor://add?host=box&token=a%20b", .badToken),
        ("fleetmonitor://add?host=box&token=t&port=0", .badAddress(.badPort)),
        ("fleetmonitor://add?host=box&token=t&port=99999", .badAddress(.badPort)),
        ("fleetmonitor://add?host=box&token=t&port=+80", .badAddress(.badPort)),
        ("fleetmonitor://add?host=evil.com&token=t", .badAddress(.notTailnet)),
        ("fleetmonitor://add?host=evil.com/x.ts.net&token=t", .badAddress(.malformed)),
        ("fleetmonitor://add?host=8.8.8.8&token=t", .badAddress(.notTailnet)),
        ("fleetmonitor://add?host=box&token=t&name=01234567890123456789012345678901234567890", .badName),
    ])
    func rejects(text: String, problem: MachineLink.Problem) {
        let error = #expect(throws: MachineLink.Problem.self) { try MachineLink(text) }
        #expect(error == problem)
    }

    @Test func rejectsVeryLongLinks() {
        let text = "fleetmonitor://add?host=box&token=" + String(repeating: "a", count: 3000)
        #expect(throws: MachineLink.Problem.notALink) { try MachineLink(text) }
    }
}

struct AddressTests {
    @Test(arguments: [
        ("100.64.0.1", "100.64.0.1:9977"), (" 100.127.255.254:80 ", "100.127.255.254:80"), ("DeskTop", "desktop:9977"),
        ("mac.tail1234.ts.net.", "mac.tail1234.ts.net:9977"),
    ])
    func accepts(text: String, full: String) throws {
        #expect(try MachineAddress(parsing: text).fullText == full)
    }

    @Test(arguments: [
        ("", MachineAddress.Problem.empty), ("100.63.0.1", .notTailnet), ("100.128.0.1", .notTailnet), ("192.168.1.4", .notTailnet),
        ("100.64.0", .malformed), ("100.64.0.256", .malformed), ("100.064.0.1", .malformed), ("a b", .malformed), ("a..ts.net", .malformed),
        ("-a", .malformed), ("ts.net", .notTailnet), ("evilts.net", .notTailnet), ("box:", .badPort), ("box:x", .badPort), ("fd7a::1", .malformed),
    ])
    func rejects(text: String, problem: MachineAddress.Problem) {
        let error = #expect(throws: MachineAddress.Problem.self) { try MachineAddress(parsing: text) }
        #expect(error == problem)
    }

    @Test func buildsURLs() throws {
        let url = try MachineAddress(parsing: "box:81").url(scheme: "ws", path: "/v1/stream", query: [URLQueryItem(name: "detail", value: "1")])
        #expect(url.absoluteString == "ws://box:81/v1/stream?detail=1")
    }
}
