import Foundation
import DuoCore

/// URLSession-backed fetcher for the metadata pipeline. Ephemeral: no cookies or cache are kept on disk.
final class URLSessionHTTP: HTTPFetching, @unchecked Sendable {
    private let session: URLSession
    /// Test hook (`-duoOffline`): behaves exactly like a phone without a connection.
    private let forcedOffline: Bool

    init(forcedOffline: Bool = false) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 25
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        self.session = URLSession(configuration: config)
        self.forcedOffline = forcedOffline
    }

    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResponse {
        if forcedOffline { throw URLError(.notConnectedToInternet) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return HTTPResponse(status: http.statusCode, finalURL: http.url ?? url, body: data,
                            contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    /// Downloads the first candidate that really is a picture. Covers on TikTok and Instagram are signed links that
    /// expire within hours, which is why Duo keeps its own copy.
    func downloadImage(_ candidates: [URL]) async -> Data? {
        for url in candidates.prefix(4) {
            let headers = ["User-Agent": UserAgent.iPhone, "Accept": "image/avif,image/webp,image/png,image/jpeg,*/*;q=0.8"]
            guard let r = try? await get(url, headers: headers), r.status == 200 else { continue }
            let type = (r.contentType ?? "").lowercased()
            // YouTube answers missing thumbnails with a tiny grey placeholder.
            if r.body.count > 2500 && (type.hasPrefix("image/") || type.isEmpty || type.contains("octet-stream")) { return r.body }
        }
        return nil
    }

    func post(_ url: URL, headers: [String: String], body: Data, timeout: TimeInterval) async throws -> (status: Int, body: Data) {
        if forcedOffline { throw URLError(.notConnectedToInternet) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = body
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: request)
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }
}
