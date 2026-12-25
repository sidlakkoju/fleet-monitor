import Foundation
import Testing
@testable import FleetMonitor

struct TransportSecurityTests {
    private func error(_ url: String) async -> Int? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 3
        do {
            _ = try await URLSession(configuration: config).data(from: URL(string: url)!)
            return nil
        } catch {
            return (error as NSError).code
        }
    }

    @Test(arguments: ["http://100.64.0.1:1/", "http://100.127.255.254:1/", "http://no-such-box.tail0000.ts.net:1/", "http://no-such-box:1/", "http://127.0.0.1:1/"])
    func tailnetIsAllowed(url: String) async {
        let code = await error(url)
        print("ATS", url, code ?? 0)
        #expect(code != NSURLErrorAppTransportSecurityRequiresSecureConnection)
    }

    @Test(arguments: ["http://100.128.0.1:1/", "http://100.63.0.1:1/", "http://192.0.2.1:1/", "http://example.com/"])
    func othersAreBlocked(url: String) async {
        let code = await error(url)
        print("ATS", url, code ?? 0)
        #expect(code == NSURLErrorAppTransportSecurityRequiresSecureConnection)
    }
}
