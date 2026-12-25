import Foundation

final class AgentClient: Sendable {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 8
        config.waitsForConnectivity = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: config, delegate: RedirectBlocker(), delegateQueue: nil)
    }

    func snapshot(of machine: Machine) async throws(AgentProblem) -> Sample {
        do {
            let request = Self.request(machine, scheme: "http", path: "/v1/snapshot")
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, let problem = AgentProblem(status: http.statusCode) { throw problem }
            return try Self.read(data)
        } catch {
            throw AgentProblem(error)
        }
    }

    func close() { session.invalidateAndCancel() }

    static func request(_ machine: Machine, scheme: String, path: String, query: [URLQueryItem] = []) -> URLRequest {
        var request = URLRequest(url: machine.address.url(scheme: scheme, path: path, query: query))
        request.setValue("Bearer \(machine.token)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func read(_ data: Data) throws -> Sample {
        struct Version: Decodable { var v: Int }
        if let version = try? JSONDecoder().decode(Version.self, from: data).v, version != Sample.supportedVersion {
            throw AgentProblem.agent("It speaks protocol \(version); this app needs \(Sample.supportedVersion).")
        }
        return try Sample.decode(data)
    }
}

final class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
