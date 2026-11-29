// duo-probe — measures metadata extraction on real public links.
// Usage: swift run -c release duo-probe links.txt > results.jsonl
// links.txt lines: "<kind>\t<url>" (kind: trend | product | page). Only the public DuoCore API common to all 1.x
// versions is used here, so the same file measures the previous release for a before/after comparison;
// version-specific fields come from Extras.swift.
import Foundation
import DuoCore
#if canImport(ImageIO)
import ImageIO
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class CountingHTTP: HTTPFetching, @unchecked Sendable {
    let session: URLSession
    var count = 0
    let lock = NSLock()
    init() {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.timeoutIntervalForResource = 20
        session = URLSession(configuration: c)
    }
    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResponse {
        lock.lock(); count += 1; lock.unlock()
        var r = URLRequest(url: url)
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: r)
        let h = resp as? HTTPURLResponse
        return HTTPResponse(status: h?.statusCode ?? 0, finalURL: h?.url ?? url, body: data.prefix(3_000_000),
                            contentType: h?.value(forHTTPHeaderField: "Content-Type"))
    }
}

/// Downloads the first usable cover and reports its pixel size.
func checkImage(_ candidates: [URL], http: CountingHTTP) async -> (ok: Bool, width: Int, height: Int) {
    for url in candidates.prefix(3) {
        guard let r = try? await http.get(url, headers: ["User-Agent": UserAgent.iPhone]), r.status == 200, r.body.count > 2500 else { continue }
        #if canImport(ImageIO)
        if let src = CGImageSourceCreateWithData(r.body as CFData, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] {
            let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 0, h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 0
            return (true, w, h)
        }
        #endif
        return (true, 0, 0)
    }
    return (false, 0, 0)
}

let path = CommandLine.arguments.dropFirst().first ?? "links.txt"
let lines = (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n").map(String.init) ?? []
for line in lines where !line.hasPrefix("#") && !line.trimmingCharacters(in: .whitespaces).isEmpty {
    let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
    guard parts.count == 2, let url = URL(string: parts[1].trimmingCharacters(in: .whitespaces)) else { continue }
    let http = CountingHTTP()
    let pipeline = MetadataPipeline(http: http, acceptLanguage: "lv,en;q=0.8,ru;q=0.6")
    let started = Date()
    let r = await pipeline.resolve(url)
    let elapsed = Date().timeIntervalSince(started)
    let requests = http.count
    let image = await checkImage(r.imageCandidates, http: http)
    var row: [String: Any] = [
        "kind": parts[0], "url": url.absoluteString, "title": r.metadata.title ?? NSNull(),
        "hasImage": r.metadata.imageURL != nil || !r.imageCandidates.isEmpty,
        "imageDownloaded": image.ok, "imageWidth": image.width, "imageHeight": image.height,
        "price": r.metadata.priceText ?? NSNull(), "author": r.metadata.author ?? NSNull(),
        "unavailable": r.metadata.isUnavailable, "reached": r.reachedNetwork,
        "requests": requests, "seconds": (elapsed * 100).rounded() / 100,
    ]
    for (k, v) in probeExtras(r) { row[k] = v }
    if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]), let s = String(data: data, encoding: .utf8) {
        print(s)
        fflush(stdout)
    }
}
