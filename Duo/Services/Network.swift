import Foundation
import DuoCore

/// URLSession-backed fetcher for the metadata pipeline. Ephemeral: no cookies or cache are kept on disk.
/// Safety limits (DuoCore.FetchLimits): at most 8 redirects, never to a local or private address, and at most a few
/// megabytes read from any answer — a page that never ends or a huge file cannot hang or fill the phone.
final class URLSessionHTTP: NSObject, HTTPFetching, URLSessionTaskDelegate, @unchecked Sendable {
    private var session: URLSession!
    /// Test hook (`-duoOffline`): behaves exactly like a phone without a connection.
    private let forcedOffline: Bool
    private let lock = NSLock()
    private var redirects: [Int: Int] = [:]

    init(forcedOffline: Bool = false) {
        self.forcedOffline = forcedOffline
        super.init()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = FetchLimits.requestTimeout
        config.timeoutIntervalForResource = FetchLimits.resourceTimeout
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        self.session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResponse {
        try await get(url, headers: headers, maxBytes: FetchLimits.maxPageBytes)
    }

    func get(_ url: URL, headers: [String: String], maxBytes: Int) async throws -> HTTPResponse {
        if forcedOffline { throw URLError(.notConnectedToInternet) }
        guard URLSafety.isAllowed(url) else { throw URLError(.unsupportedURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        // Read at most `maxBytes`; the rest of an oversized answer is never downloaded.
        var data = Data()
        if http.expectedContentLength > 0 { data.reserveCapacity(Int(min(http.expectedContentLength, Int64(maxBytes)))) }
        var buffer = [UInt8]()
        buffer.reserveCapacity(64 * 1024)
        for try await byte in bytes {
            buffer.append(byte)
            if buffer.count == 64 * 1024 {
                data.append(contentsOf: buffer); buffer.removeAll(keepingCapacity: true)
                if data.count >= maxBytes { break }
            }
        }
        if !buffer.isEmpty && data.count < maxBytes { data.append(contentsOf: buffer) }
        if data.count > maxBytes { data = data.prefix(maxBytes) }
        return HTTPResponse(status: http.statusCode, finalURL: http.url ?? url, body: data,
                            contentType: http.value(forHTTPHeaderField: "Content-Type"))
    }

    /// Follows a redirect only to a public http(s) address and only `FetchLimits.maxRedirects` times per request.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        lock.lock()
        let count = (redirects[task.taskIdentifier] ?? 0) + 1
        redirects[task.taskIdentifier] = count
        lock.unlock()
        guard count <= FetchLimits.maxRedirects, let next = request.url, URLSafety.isAllowed(next) else {
            completionHandler(nil)   // stop here; the caller sees the redirect answer itself
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock(); redirects[task.taskIdentifier] = nil; lock.unlock()
    }

    /// Downloads the first candidate that really is a picture. Covers on TikTok and Instagram are signed links that
    /// expire within hours, which is why Duo keeps its own copy.
    func downloadImage(_ candidates: [URL]) async -> Data? {
        for url in candidates.prefix(4) {
            let headers = ["User-Agent": UserAgent.iPhone, "Accept": "image/avif,image/webp,image/png,image/jpeg,*/*;q=0.8"]
            guard let r = try? await get(url, headers: headers, maxBytes: FetchLimits.maxImageBytes), r.status == 200 else { continue }
            let type = (r.contentType ?? "").lowercased()
            // YouTube answers missing thumbnails with a tiny grey placeholder; a cut-off file is not a picture.
            guard r.body.count < FetchLimits.maxImageBytes else { continue }
            if r.body.count > 2500 && (type.hasPrefix("image/") || type.isEmpty || type.contains("octet-stream")) { return r.body }
        }
        return nil
    }
}
