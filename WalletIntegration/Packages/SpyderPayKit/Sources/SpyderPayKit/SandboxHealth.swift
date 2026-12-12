import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Public liveness contract from kepler-pay 0.29.0, /health/live.
/// Liveness is not bank readiness, identity verification, or a financial result.
public struct SandboxHealth: Decodable, Sendable {
    public let alive: Bool
    public let real_money: Bool
    public let api_version: Int

    public func validate() throws {
        guard alive, !real_money, api_version == 3 else { throw WalletError.invalidResponse }
    }

    public static func check(origin: URL) async throws -> Self {
        guard let c = URLComponents(url: origin, resolvingAgainstBaseURL: false),
              c.scheme == "https", let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              ["", "/"].contains(c.path),
              let url = URL(string: "/health/live", relativeTo: origin)?.absoluteURL else { throw WalletError.invalidInput }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 8; config.timeoutIntervalForResource = 10
        let session = URLSession(configuration: config, delegate: HealthNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw WalletError.invalidResponse }
        guard http.statusCode == 200 else { throw WalletError.http(http.statusCode) }
        guard data.count <= 4096 else { throw WalletError.invalidResponse }
        let health = try JSONDecoder().decode(Self.self, from: data)
        try health.validate()
        return health
    }
}

private final class HealthNoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
