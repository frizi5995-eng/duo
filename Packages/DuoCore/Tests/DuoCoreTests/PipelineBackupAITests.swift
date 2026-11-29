import XCTest
@testable import DuoCore

/// Answers requests from a table instead of the network. Keys are "<user agent kind>|<url prefix>" or just a url prefix.
final class StubHTTP: HTTPFetching, @unchecked Sendable {
    struct Offline: Error {}
    struct Reply { var status = 200; var body = ""; var finalURL: String?; var contentType: String? = "text/html; charset=utf-8" }
    var replies: [(prefix: String, agent: String?, reply: Reply)] = []
    var offline = false
    private(set) var requested: [String] = []
    private let lock = NSLock()

    func on(_ prefix: String, agent: String? = nil, _ reply: Reply) { replies.append((prefix, agent, reply)) }

    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResponse {
        lock.lock(); requested.append(url.absoluteString); lock.unlock()
        if offline { throw Offline() }
        let ua = headers["User-Agent"] ?? ""
        for entry in replies where url.absoluteString.hasPrefix(entry.prefix) {
            if let agent = entry.agent, !ua.contains(agent) { continue }
            let final = entry.reply.finalURL.flatMap { URL(string: $0) } ?? url
            return HTTPResponse(status: entry.reply.status, finalURL: final, body: Data(entry.reply.body.utf8), contentType: entry.reply.contentType)
        }
        return HTTPResponse(status: 404, finalURL: url, body: Data(), contentType: nil)
    }
}

final class PipelineTests: XCTestCase {

    func testYouTubeShortUsesOEmbedAndVerticalCover() async {
        let http = StubHTTP()
        http.on("https://www.youtube.com/oembed", .init(body: #"{"title":"Mini pies","author_name":"YouTube","thumbnail_url":"https://i.ytimg.com/vi/xCSifKKaw2M/hq2.jpg"}"#, contentType: "application/json"))
        http.on("https://www.youtube.com/shorts/xCSifKKaw2M", .init(body: #"<meta property="og:title" content="Mini pies"><meta property="og:description" content="Which pies did you get right?">"#))
        let r = await MetadataPipeline(http: http).resolve(URL(string: "https://youtube.com/shorts/xCSifKKaw2M?si=abc")!)
        XCTAssertEqual(r.link.canonicalKey, "youtube:xCSifKKaw2M")
        XCTAssertEqual(r.metadata.title, "Mini pies")
        XCTAssertEqual(r.metadata.author, "YouTube")
        XCTAssertEqual(r.metadata.summary, "Which pies did you get right?")
        XCTAssertEqual(r.imageCandidates.first?.lastPathComponent, "oar2.jpg")
        XCTAssertTrue(r.reachedNetwork)
        XCTAssertFalse(r.metadata.isUnavailable)
    }

    func testDeletedYouTubeVideoIsReportedUnavailable() async {
        let http = StubHTTP()
        http.on("https://www.youtube.com/oembed", .init(status: 404, body: "Not Found"))
        let r = await MetadataPipeline(http: http).resolve(URL(string: "https://www.youtube.com/watch?v=aaaaaaaaaaa")!)
        XCTAssertTrue(r.metadata.isUnavailable)
        XCTAssertNil(r.metadata.title)
    }

    func testTikTokShortLinkResolvesToVideoID() async {
        let http = StubHTTP()
        let json = #"{"__DEFAULT_SCOPE__":{"webapp.reflow.video.detail":{"statusCode":0,"itemInfo":{"itemStruct":{"desc":"Couple trend to try #couple","video":{"cover":"https://cdn.example/cover.jpg"},"author":{"nickname":"Anna"}}}}}}"#
        http.on("https://vm.tiktok.com/ZMabc", .init(body: "<script id=\"__UNIVERSAL_DATA_FOR_REHYDRATION__\">\(json)</script>",
                                                      finalURL: "https://www.tiktok.com/@anna/video/7123456789012345678?_r=1&_t=xyz"))
        let r = await MetadataPipeline(http: http).resolve(URL(string: "https://vm.tiktok.com/ZMabc/")!)
        XCTAssertEqual(r.link.canonicalKey, "tiktok:7123456789012345678")
        XCTAssertEqual(r.link.url.absoluteString, "https://www.tiktok.com/@anna/video/7123456789012345678")
        XCTAssertEqual(r.metadata.title, "Couple trend to try")
        XCTAssertEqual(r.metadata.author, "Anna")
        XCTAssertEqual(r.imageCandidates.first?.absoluteString, "https://cdn.example/cover.jpg")
        XCTAssertEqual(http.requested.count, 1, "one request must be enough when the page carries everything")
    }

    func testInstagramFallsBackToSecondVisitorAndDetectsMissingPost() async {
        let http = StubHTTP()
        http.on("https://www.instagram.com/reel/AAA111/", agent: "iPhone", .init(body: "<title>Instagram</title>"))
        http.on("https://www.instagram.com/reel/AAA111/", agent: "facebookexternalhit",
                .init(body: #"<meta property="og:title" content="Kate on Instagram: &quot;Winter date idea&quot;"><meta property="og:image" content="https://cdn.example/i.jpg">"#))
        let ok = await MetadataPipeline(http: http).resolve(URL(string: "https://www.instagram.com/reel/AAA111/?igsh=1")!)
        XCTAssertEqual(ok.metadata.title, "Winter date idea")
        XCTAssertEqual(ok.metadata.author, "Kate")
        XCTAssertFalse(ok.metadata.isUnavailable)

        http.on("https://www.instagram.com/reel/GONE/", .init(body: "<title>Instagram</title>"))
        let gone = await MetadataPipeline(http: http).resolve(URL(string: "https://www.instagram.com/reel/GONE/")!)
        XCTAssertTrue(gone.metadata.isUnavailable)
        XCTAssertTrue(gone.reachedNetwork)
    }

    func testShopTriesNextVisitorWhenBlocked() async {
        let http = StubHTTP()
        http.on("https://www.zara.com/item.html", agent: "iPhone", .init(status: 403))
        http.on("https://www.zara.com/item.html", agent: "WhatsApp",
                .init(body: #"<meta property="og:title" content="Jacket"><meta property="og:image" content="https://static.zara.net/j.jpg"><meta property="product:price:amount" content="59.95"><meta property="product:price:currency" content="EUR">"#))
        let r = await MetadataPipeline(http: http).resolve(URL(string: "https://www.zara.com/item.html?utm_source=ig")!)
        XCTAssertEqual(r.metadata.title, "Jacket")
        XCTAssertEqual(r.metadata.priceText, "59,95 €")
        XCTAssertEqual(r.metadata.siteName, "zara.com")
        XCTAssertEqual(r.link.canonicalKey, "web:zara.com/item.html")
    }

    func testOfflineKeepsTheLinkAndInventsNothing() async {
        let http = StubHTTP(); http.offline = true
        let r = await MetadataPipeline(http: http).resolve(URL(string: "https://www.tiktok.com/@a/video/7000000000000000001")!)
        XCTAssertFalse(r.reachedNetwork)
        XCTAssertEqual(r.link.canonicalKey, "tiktok:7000000000000000001")
        XCTAssertNil(r.metadata.title)
        XCTAssertNil(r.metadata.summary)
        XCTAssertFalse(r.metadata.isUnavailable)
        XCTAssertTrue(r.imageCandidates.isEmpty)
    }
}

final class BackupTests: XCTestCase {

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("duo-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func sampleManifest() -> BackupManifest {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        return BackupManifest(
            createdAt: t, appVersion: "1.0.0",
            collections: [.init(id: "c1", name: "Италия 2026", createdAt: t)],
            trends: [.init(id: "t1", urlString: "https://www.tiktok.com/@a/video/1", canonicalKey: "tiktok:1", platform: "tiktok",
                           title: "Тренд", summary: "Описание", author: "Автор", note: "Личная заметка", aiSummary: "", aiAnalyzedAt: nil,
                           categories: ["couple"], imageName: "aaa.jpg", isFilmed: true, filmedAt: t, attachmentName: "bbb.mov",
                           attachmentIsVideo: true, isUnavailable: false, metadataFetchedAt: t, createdAt: t, collectionIDs: ["c1"])],
            wishes: [.init(id: "w1", title: "Кольцо", owner: "partner", priceText: "129 €", urlString: "", canonicalKey: "",
                           details: "16 размер", note: "сюрприз", priority: 2, status: "wanted", imageName: nil, metadataFetchedAt: nil, createdAt: t)],
            ideas: [.init(id: "i1", title: "Каток", details: "", urlString: "", canonicalKey: "", imageName: nil, isDone: false,
                          doneAt: nil, metadataFetchedAt: nil, createdAt: t, collectionIDs: ["c1"])])
    }

    func testRoundTripKeepsDataAndMediaBytes() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let media = dir.appendingPathComponent("media"), restored = dir.appendingPathComponent("restored")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        let image = Data((0..<70_000).map { UInt8($0 % 251) })
        let video = Data((0..<2_300_000).map { UInt8(($0 * 7) % 253) })     // larger than one copy chunk
        try image.write(to: media.appendingPathComponent("aaa.jpg"))
        try video.write(to: media.appendingPathComponent("bbb.mov"))

        let file = dir.appendingPathComponent("test.duobackup")
        let written = try BackupArchive.write(manifest: sampleManifest(), mediaNames: ["aaa.jpg", "bbb.mov", "missing.jpg", "aaa.jpg", "../evil"],
                                              mediaDirectory: media, to: file)
        XCTAssertEqual(written.media.map { $0.name }, ["aaa.jpg", "bbb.mov"])

        XCTAssertEqual(try BackupArchive.readManifest(from: file), written)
        let read = try BackupArchive.read(from: file, extractingMediaTo: restored)
        XCTAssertEqual(read.trends, sampleManifest().trends)
        XCTAssertEqual(read.wishes.first?.note, "сюрприз")
        XCTAssertEqual(read.collections.first?.name, "Италия 2026")
        XCTAssertEqual(try Data(contentsOf: restored.appendingPathComponent("aaa.jpg")), image)
        XCTAssertEqual(try Data(contentsOf: restored.appendingPathComponent("bbb.mov")), video)
    }

    func testRejectsForeignTruncatedAndUnsafeFiles() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let notBackup = dir.appendingPathComponent("photo.jpg")
        try Data("hello world, definitely not a backup".utf8).write(to: notBackup)
        XCTAssertThrowsError(try BackupArchive.readManifest(from: notBackup)) { XCTAssertEqual($0 as? BackupError, .notABackup) }

        // Valid header that promises more media than the file holds.
        let media = dir.appendingPathComponent("media")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 5000).write(to: media.appendingPathComponent("a.jpg"))
        let file = dir.appendingPathComponent("ok.duobackup")
        try BackupArchive.write(manifest: sampleManifest(), mediaNames: ["a.jpg"], mediaDirectory: media, to: file)
        let whole = try Data(contentsOf: file)
        let cut = dir.appendingPathComponent("cut.duobackup")
        try whole.prefix(whole.count - 2000).write(to: cut)
        XCTAssertThrowsError(try BackupArchive.read(from: cut, extractingMediaTo: dir.appendingPathComponent("r1"))) {
            XCTAssertEqual($0 as? BackupError, .corrupted)
        }

        XCTAssertFalse(BackupArchive.isSafeMediaName("../../etc/passwd"))
        XCTAssertFalse(BackupArchive.isSafeMediaName("a/b.jpg"))
        XCTAssertFalse(BackupArchive.isSafeMediaName(".hidden"))
        XCTAssertFalse(BackupArchive.isSafeMediaName(""))
        XCTAssertTrue(BackupArchive.isSafeMediaName("3F2504E0-4F89-11D3-9A0C-0305E82C3301_t.jpg"))
    }
}

final class ExportAndSearchTests: XCTestCase {

    func testTextExportHasLinksAndNoPrivateFields() {
        let text = WishlistTextExport.make(heading: "Wishlist Арины", items: [
            WishExportItem(title: "Кольцо", priceText: "129 €", details: "16 размер, золото", urlString: "https://shop.example/ring"),
            WishExportItem(title: " Книга "),
        ])
        XCTAssertEqual(text, "Wishlist Арины\n\n1. Кольцо — 129 €\n   16 размер, золото\n   https://shop.example/ring\n2. Книга")
        XCTAssertEqual(WishlistTextExport.make(heading: "", items: [WishExportItem(title: "A")]), "1. A")
    }

    func testSearchMatchesAllWordsCaseAndYo() {
        XCTAssertTrue(SearchMatcher.matches(query: "", in: ["anything"]))
        XCTAssertTrue(SearchMatcher.matches(query: "  ИТАЛИЯ тренд ", in: ["Тренд для пары", "Италия 2026"]))
        XCTAssertTrue(SearchMatcher.matches(query: "елка", in: ["Нарядить ёлку"]) == false)
        XCTAssertTrue(SearchMatcher.matches(query: "елку", in: ["Нарядить ёлку"]))
        XCTAssertFalse(SearchMatcher.matches(query: "италия зима", in: ["Италия 2026"]))
    }
}

final class ClaudeAPITests: XCTestCase {

    private func body(model: String, cover: Data?) throws -> [String: Any] {
        let input = TrendAnalysisInput(caption: "Couple trend #fyp", author: "Anna", platformName: "TikTok", coverJPEG: cover, languageName: "Russian")
        let data = try ClaudeAPI.requestBody(model: model, input: input)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testRequestShape() throws {
        let b = try body(model: ClaudeAPI.defaultModel, cover: Data([0xFF, 0xD8, 0xFF]))
        XCTAssertEqual(b["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(b["fallbacks"] as? String, "default")
        XCTAssertNil(b["temperature"]); XCTAssertNil(b["thinking"])
        let config = try XCTUnwrap(b["output_config"] as? [String: Any])
        XCTAssertEqual(config["effort"] as? String, "low")
        let format = try XCTUnwrap(config["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        let schema = try XCTUnwrap(format["schema"] as? [String: Any])
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        XCTAssertEqual(Set(schema["required"] as? [String] ?? []), ["enough_information", "summary", "categories"])
        let messages = try XCTUnwrap(b["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.first?["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["image", "text"])
        XCTAssertEqual((content[0]["source"] as? [String: Any])?["data"] as? String, "/9j/")
        XCTAssertTrue((content[1]["text"] as? String)?.contains("Russian") ?? false)

        let headers = ClaudeAPI.headers(apiKey: "sk-test", model: ClaudeAPI.defaultModel)
        XCTAssertEqual(headers["anthropic-version"], "2026-10-21")
        XCTAssertEqual(headers["x-api-key"], "sk-test")
        XCTAssertEqual(headers["anthropic-beta"], "server-side-fallback-2026-07-01")
    }

    func testModelsWithoutServerFallbackOmitIt() throws {
        let b = try body(model: "claude-haiku-5-5", cover: nil)
        XCTAssertNil(b["fallbacks"])
        XCTAssertNil(ClaudeAPI.headers(apiKey: "k", model: "claude-haiku-5-5")["anthropic-beta"])
        let content = try XCTUnwrap((b["messages"] as? [[String: Any]])?.first?["content"] as? [[String: Any]])
        XCTAssertEqual(content.count, 1)
    }

    func testParsesAnswersAndErrors() {
        func answer(_ inner: String, stop: String = "end_turn") -> Data {
            let escaped = inner.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            return Data(#"{"type":"message","stop_reason":"\#(stop)","content":[{"type":"thinking","thinking":""},{"type":"text","text":"\#(escaped)"}]}"#.utf8)
        }
        let good = ClaudeAPI.parse(status: 200, body: answer(#"{"enough_information":true,"summary":" Пара повторяет танец. ","categories":["couple","dance","funny","nonsense"]}"#))
        XCTAssertEqual(good, .success(TrendAnalysisResult(summary: "Пара повторяет танец.", categories: [.couple, .dance], enoughInformation: true)))

        let unsure = ClaudeAPI.parse(status: 200, body: answer(#"{"enough_information":false,"summary":"maybe something","categories":[]}"#))
        XCTAssertEqual(unsure, .success(TrendAnalysisResult(summary: "", categories: [], enoughInformation: false)))

        XCTAssertEqual(ClaudeAPI.parse(status: 200, body: answer("{}", stop: "refusal")), .failure(.refused))
        XCTAssertEqual(ClaudeAPI.parse(status: 200, body: Data("not json".utf8)), .failure(.unexpectedAnswer))
        let err = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
        XCTAssertEqual(ClaudeAPI.parse(status: 401, body: err), .failure(.invalidKey))
        XCTAssertEqual(ClaudeAPI.parse(status: 402, body: err), .failure(.billing))
        XCTAssertEqual(ClaudeAPI.parse(status: 404, body: err), .failure(.modelUnavailable))
        XCTAssertEqual(ClaudeAPI.parse(status: 429, body: err), .failure(.rateLimited))
        XCTAssertEqual(ClaudeAPI.parse(status: 529, body: err), .failure(.overloaded))
        XCTAssertEqual(ClaudeAPI.parse(status: 400, body: err), .failure(.badRequest("invalid x-api-key")))
    }
}
