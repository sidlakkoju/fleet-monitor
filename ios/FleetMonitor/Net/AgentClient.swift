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
            return try Self.read(try await get("/v1/snapshot", from: machine))
        } catch {
            throw AgentProblem(error)
        }
    }

    func history(of machine: Machine, range: HistoryRange) async throws(AgentProblem) -> EnergyHistory {
        do {
            let data = try await get("/v1/history", from: machine, query: [
                URLQueryItem(name: "range", value: range.rawValue), URLQueryItem(name: "tz", value: TimeZone.current.identifier),
            ])
            try Self.checkVersion(data)
            return try EnergyHistory.decode(data)
        } catch {
            throw AgentProblem(error)
        }
    }

    func aiUsage(of machine: Machine, range: HistoryRange?) async throws(AgentProblem) -> AIUsage {
        do {
            let query = range.map {
                [URLQueryItem(name: "range", value: $0.rawValue), URLQueryItem(name: "tz", value: TimeZone.current.identifier)]
            }
            let data = try await get("/v1/ai", from: machine, query: query ?? [])
            try Self.checkVersion(data)
            return try AIUsage.decode(data)
        } catch {
            throw AgentProblem(error)
        }
    }

    func tokens(of machine: Machine, range: HistoryRange) async throws(AgentProblem) -> TokenUsage {
        do {
            let data = try await get("/v1/tokens", from: machine, query: [
                URLQueryItem(name: "range", value: range.rawValue), URLQueryItem(name: "tz", value: TimeZone.current.identifier),
            ])
            try Self.checkVersion(data)
            return try TokenUsage.decode(data)
        } catch {
            throw AgentProblem(error)
        }
    }

    private func get(_ path: String, from machine: Machine, query: [URLQueryItem] = []) async throws -> Data {
        let (data, response) = try await session.data(for: Self.request(machine, scheme: "http", path: path, query: query))
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 404 { throw AgentProblem.agent("It is too old for this screen. Update fleet-agent there.") }
            if let problem = AgentProblem(status: http.statusCode) { throw problem }
        }
        return data
    }

    func close() { session.invalidateAndCancel() }

    static func request(_ machine: Machine, scheme: String, path: String, query: [URLQueryItem] = []) -> URLRequest {
        var request = URLRequest(url: machine.address.url(scheme: scheme, path: path, query: query))
        request.setValue("Bearer \(machine.token)", forHTTPHeaderField: "Authorization")
        return request
    }

    static func read(_ data: Data) throws -> Sample {
        try checkVersion(data)
        return try Sample.decode(data)
    }

    private static func checkVersion(_ data: Data) throws {
        struct Version: Decodable { var v: Int }
        if let version = try? JSONDecoder().decode(Version.self, from: data).v, version != Sample.supportedVersion {
            throw AgentProblem.agent("It speaks protocol \(version); this app needs \(Sample.supportedVersion).")
        }
    }
}

final class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
