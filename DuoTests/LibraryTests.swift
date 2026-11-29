import XCTest
import SwiftData
import PDFKit
import DuoCore
@testable import Duo

/// Tests of the app layer against a real SwiftData store (in memory or in a temp folder) and a real media folder.
/// The network is switched off here on purpose: fetching logic is covered by DuoCore's pipeline tests.
@MainActor
final class LibraryTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("duo-app-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeLibrary(storeURL: URL? = nil, mediaFolder: String = "media") throws -> Library {
        let schema = Schema(versionedSchema: DuoSchemaV1.self)
        let config = storeURL.map { ModelConfiguration(schema: schema, url: $0) } ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self, configurations: [config])
        let media = MediaStore(directory: tempDir.appendingPathComponent(mediaFolder, isDirectory: true))
        return Library(container: container, media: media, http: URLSessionHTTP(forcedOffline: true))
    }

    private func sampleJPEG(_ color: UIColor = .systemOrange, size: CGSize = CGSize(width: 900, height: 1400)) -> Data {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill(); ctx.fill(CGRect(origin: .zero, size: size))
        }.jpegData(compressionQuality: 0.9)!
    }

    // MARK: Saving and duplicates

    func testSameVideoInDifferentLinkFormsIsSavedOnce() throws {
        let library = try makeLibrary()
        let first = library.saveLink(URL(string: "https://www.tiktok.com/@anna/video/7123456789012345678?is_from_webapp=1")!, to: .trends, fetch: false)
        XCTAssertFalse(first.isDuplicate)
        let again = library.saveLink(URL(string: "https://m.tiktok.com/@anna/video/7123456789012345678?_r=1&_t=abc")!, to: .trends, fetch: false)
        XCTAssertTrue(again.isDuplicate)
        XCTAssertEqual(again.itemID, first.itemID)

        let reelA = library.saveLink(URL(string: "https://www.instagram.com/reel/DHbVbT4Jx0c/?igsh=abc")!, to: .trends, fetch: false)
        let reelB = library.saveLink(URL(string: "https://instagram.com/reels/DHbVbT4Jx0c")!, to: .trends, fetch: false)
        XCTAssertFalse(reelA.isDuplicate)
        XCTAssertTrue(reelB.isDuplicate)

        XCTAssertEqual(try library.context.fetch(FetchDescriptor<Trend>()).count, 2)
        // The stored address is the clean one.
        XCTAssertEqual(library.trend(id: first.itemID)?.urlString, "https://www.tiktok.com/@anna/video/7123456789012345678")
    }

    func testSectionsKeepTheirOwnDuplicates() throws {
        let library = try makeLibrary()
        let url = URL(string: "https://shop.example.com/item/42?utm_source=ig")!
        XCTAssertFalse(library.saveLink(url, to: .wishlist, owner: .partner, fetch: false).isDuplicate)
        XCTAssertTrue(library.saveLink(URL(string: "https://www.shop.example.com/item/42/")!, to: .wishlist, owner: .mine, fetch: false).isDuplicate)
        // The same page may also be an idea — a different section, not a duplicate.
        XCTAssertFalse(library.saveLink(url, to: .ideas, fetch: false).isDuplicate)
        XCTAssertTrue(library.saveLink(url, to: .ideas, fetch: false).isDuplicate)
    }

    func testOfflineSaveKeepsTheLinkAndStaysPending() async throws {
        let library = try makeLibrary()
        let result = library.saveLink(URL(string: "https://www.youtube.com/shorts/xCSifKKaw2M")!, to: .trends, fetch: false)
        await library.refreshTrend(id: result.itemID)
        let trend = try XCTUnwrap(library.trend(id: result.itemID))
        XCTAssertNil(trend.metadataFetchedAt, "without a connection the item must stay marked as pending")
        XCTAssertEqual(trend.title, "", "nothing may be invented for a video that could not be read")
        XCTAssertEqual(trend.displayTitle, "YouTube")
        XCTAssertFalse(trend.isUnavailable)
    }

    // MARK: Collections

    func testCollectionsCreateRenameDeleteAndShareBetweenTrendsAndIdeas() throws {
        let library = try makeLibrary()
        let italy = try XCTUnwrap(library.collection(named: "  Италия 2026 "))
        XCTAssertEqual(italy.name, "Италия 2026")
        XCTAssertEqual(library.collection(named: "италия 2026")?.id, italy.id, "names are matched case-insensitively")
        XCTAssertNil(library.collection(named: "   "))
        let winter = try XCTUnwrap(library.collection(named: "Зима"))

        let trendID = library.saveLink(URL(string: "https://www.tiktok.com/@a/video/7000000000000000001")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(library.trend(id: trendID))
        let idea = library.addIdea(title: "Ужин в Риме")
        library.toggle(italy, for: trend)
        library.toggle(winter, for: trend)
        library.toggle(italy, for: idea)
        XCTAssertEqual(Set(trend.collections.map { $0.name }), ["Италия 2026", "Зима"])
        XCTAssertEqual(italy.trends.count, 1)
        XCTAssertEqual(italy.ideas.count, 1, "one collection groups trends and ideas")

        XCTAssertFalse(library.rename(winter, to: "Италия 2026"), "two collections cannot share a name")
        XCTAssertTrue(library.rename(winter, to: "Зима 2027"))
        XCTAssertEqual(library.allCollections().map { $0.name }.sorted(), ["Зима 2027", "Италия 2026"])

        library.toggle(winter, for: trend)
        XCTAssertEqual(trend.collections.map { $0.name }, ["Италия 2026"])

        library.delete(italy)
        XCTAssertEqual(library.allCollections().count, 1)
        XCTAssertNotNil(library.trend(id: trendID), "deleting a collection never deletes its items")
        XCTAssertTrue(library.trend(id: trendID)?.collections.isEmpty ?? false)
        XCTAssertTrue(library.idea(id: idea.id)?.collections.isEmpty ?? false)
    }

    // MARK: Media

    func testImagesAreStoredWithThumbnailsAndRemovedWithTheirItem() async throws {
        let library = try makeLibrary()
        let imported = await library.importImage(sampleJPEG())
        let name = try XCTUnwrap(imported)
        XCTAssertTrue(library.media.exists(name))
        XCTAssertTrue(library.media.exists(MediaStore.thumbnailName(for: name)))
        let loaded = await library.media.thumbnail(for: name)
        let thumb = try XCTUnwrap(loaded)
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height) * thumb.scale, 521)
        XCTAssertNil(library.media.saveImage(Data("not an image".utf8)))

        let wish = library.addWish(title: "Кольцо", owner: .partner)
        wish.imageName = name
        library.save()
        library.delete(wish)
        XCTAssertFalse(library.media.exists(name))
        XCTAssertFalse(library.media.exists(MediaStore.thumbnailName(for: name)))
    }

    // MARK: Persistence

    func testDataSurvivesReopeningTheStore() throws {
        let storeURL = tempDir.appendingPathComponent("duo.store")
        var trendID = "", wishID = ""
        do {
            let library = try makeLibrary(storeURL: storeURL)
            trendID = library.saveLink(URL(string: "https://youtu.be/xCSifKKaw2M")!, to: .trends, fetch: false).itemID
            let trend = try XCTUnwrap(library.trend(id: trendID))
            trend.title = "Мини-пироги"; trend.note = "снять на кухне"; trend.categories = ["food"]; trend.isFilmed = true
            if let c = library.collection(named: "Зима") { library.toggle(c, for: trend) }
            let wish = library.addWish(title: "Плёночный фотоаппарат", owner: .mine)
            wish.priceText = "240 €"; wish.statusRaw = WishStatus.bought.rawValue
            wishID = wish.id
            library.addIdea(title: "Каток")
            library.save()
        }
        // A fresh container on the same file = the app after a restart.
        let reopened = try makeLibrary(storeURL: storeURL)
        let trend = try XCTUnwrap(reopened.trend(id: trendID))
        XCTAssertEqual(trend.title, "Мини-пироги")
        XCTAssertEqual(trend.note, "снять на кухне")
        XCTAssertEqual(trend.trendCategories, [.food])
        XCTAssertTrue(trend.isFilmed)
        XCTAssertEqual(trend.collections.map { $0.name }, ["Зима"])
        XCTAssertEqual(trend.canonicalKey, "youtube:xCSifKKaw2M")
        let wish = try XCTUnwrap(reopened.wish(id: wishID))
        XCTAssertEqual(wish.priceText, "240 €")
        XCTAssertEqual(wish.status, .bought)
        XCTAssertEqual(wish.owner, .mine)
        XCTAssertEqual(try reopened.context.fetch(FetchDescriptor<Idea>()).first?.title, "Каток")
    }

    // MARK: Backup

    func testBackupRestoresEverythingIntoAnEmptyLibrary() async throws {
        let source = try makeLibrary(mediaFolder: "media-a")
        let collection = try XCTUnwrap(source.collection(named: "Италия 2026"))
        let trendID = source.saveLink(URL(string: "https://www.tiktok.com/@a/video/7000000000000000002")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(source.trend(id: trendID))
        trend.title = "Закат"; trend.summary = "Описание"; trend.note = "заметка"; trend.aiSummary = "Объяснение"
        trend.aiAnalyzedAt = Date(timeIntervalSince1970: 1_800_000_000); trend.isFilmed = true
        let coverName = await source.importImage(sampleJPEG(.systemTeal))
        trend.imageName = try XCTUnwrap(coverName)
        trend.attachmentName = try XCTUnwrap(source.media.saveVideo(Data(repeating: 7, count: 120_000), fileExtension: "mov"))
        trend.attachmentIsVideo = true
        source.toggle(collection, for: trend)
        let wish = source.addWish(title: "Кольцо", owner: .partner)
        wish.priceText = "129 €"; wish.note = "сюрприз"; wish.priority = 2; wish.statusRaw = WishStatus.gifted.rawValue
        let wishImage = await source.importImage(sampleJPEG(.systemPink, size: CGSize(width: 600, height: 600)))
        wish.imageName = try XCTUnwrap(wishImage)
        let idea = source.addIdea(title: "Каток")
        idea.isDone = true; source.toggle(collection, for: idea)
        source.save()

        let file = try await BackupService.export(library: source)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(file.pathExtension, "duobackup")
        let manifest = try BackupArchive.readManifest(from: file)
        XCTAssertEqual(manifest.trends.count, 1)
        XCTAssertEqual(manifest.media.count, 5, "cover + its thumbnail, video, wish image + its thumbnail")

        // "Reinstalled app": empty store, empty media folder.
        let target = try makeLibrary(mediaFolder: "media-b")
        let summary = try await BackupService.restore(from: file, library: target)
        XCTAssertEqual(summary, RestoreSummary(trends: 1, wishes: 1, ideas: 1, collections: 1, skipped: 0))

        let restored = try XCTUnwrap(target.trend(id: trendID))
        XCTAssertEqual(restored.title, "Закат")
        XCTAssertEqual(restored.note, "заметка")
        XCTAssertEqual(restored.aiSummary, "Объяснение")
        XCTAssertNotNil(restored.aiAnalyzedAt, "a restored trend must not be sent to the AI again")
        XCTAssertTrue(restored.isFilmed)
        XCTAssertEqual(restored.collections.map { $0.name }, ["Италия 2026"])
        let cover = try XCTUnwrap(restored.imageName)
        XCTAssertTrue(target.media.exists(cover))
        XCTAssertTrue(target.media.exists(MediaStore.thumbnailName(for: cover)))
        let video = try XCTUnwrap(restored.attachmentName)
        XCTAssertEqual(try Data(contentsOf: target.media.url(for: video)).count, 120_000)
        let restoredWish = try XCTUnwrap(target.wish(id: wish.id))
        XCTAssertEqual(restoredWish.note, "сюрприз")
        XCTAssertEqual(restoredWish.status, .gifted)
        XCTAssertEqual(restoredWish.priority, 2)
        XCTAssertNotNil(restoredWish.imageName.flatMap { target.media.exists($0) ? $0 : nil })
        let restoredIdea = try XCTUnwrap(target.idea(id: idea.id))
        XCTAssertTrue(restoredIdea.isDone)
        XCTAssertEqual(restoredIdea.collections.first?.name, "Италия 2026")

        // Restoring the same file again adds nothing and breaks nothing.
        let second = try await BackupService.restore(from: file, library: target)
        XCTAssertEqual(second.total, 0)
        XCTAssertEqual(second.skipped, 3)
        XCTAssertEqual(try target.context.fetch(FetchDescriptor<Trend>()).count, 1)
        XCTAssertEqual(target.allCollections().count, 1)
    }

    func testRestoreRefusesForeignFiles() async throws {
        let library = try makeLibrary()
        let foreign = tempDir.appendingPathComponent("photo.jpg")
        try sampleJPEG().write(to: foreign)
        do {
            _ = try await BackupService.restore(from: foreign, library: library)
            XCTFail("a JPEG must not be accepted as a backup")
        } catch let error as BackupError {
            XCTAssertEqual(error, .notABackup)
        }
        XCTAssertEqual(try library.context.fetch(FetchDescriptor<Trend>()).count, 0)
    }

    // MARK: Wishlist export

    func testExportLeavesOutNotesStatusAndPriority() async throws {
        let library = try makeLibrary()
        let ring = library.addWish(title: "Кольцо с лунным камнем", owner: .partner)
        ring.priceText = "129 €"; ring.details = "16 размер"; ring.urlString = "https://shop.example.com/ring"
        ring.note = "TOP-SECRET anniversary plan"; ring.priority = 2; ring.statusRaw = WishStatus.bought.rawValue
        ring.imageName = await library.importImage(sampleJPEG(.systemGray, size: CGSize(width: 500, height: 500)))
        let book = library.addWish(title: "Книга", owner: .partner)
        library.save()

        let rows = WishlistExporter.rows(for: [ring, book], media: library.media)
        XCTAssertNotNil(rows[0].image)
        XCTAssertNil(rows[1].image)

        let text = WishlistExporter.text(heading: WishOwner.partner.exportHeading, rows: rows)
        XCTAssertTrue(text.contains("Кольцо с лунным камнем — 129 €"))
        XCTAssertTrue(text.contains("https://shop.example.com/ring"))
        XCTAssertTrue(text.contains("2. Книга"))
        for secret in ["TOP-SECRET", WishStatus.bought.title, "bought", "priority"] {
            XCTAssertFalse(text.contains(secret), "\(secret) leaked into the export")
        }

        let image = try XCTUnwrap(WishlistExporter.image(heading: "Wishlist", rows: rows))
        XCTAssertEqual(image.size.width, 390, accuracy: 1)
        XCTAssertGreaterThan(image.size.height, 200)

        // PDF: real pages, real link annotations placed over the first row (top of the page), no private text.
        let data = WishlistExporter.pdf(heading: "Wishlist", rows: rows)
        let document = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(document.pageCount, 1)
        let page = try XCTUnwrap(document.page(at: 0))
        // PDF text extraction re-flows lines and maps some Cyrillic glyphs to look-alikes, so only Latin text is compared.
        let pageText = (page.string ?? "").precomposedStringWithCanonicalMapping.filter { !$0.isWhitespace }
        XCTAssertTrue(pageText.contains("Wishlist") && pageText.contains("129"), "extracted PDF text: \(pageText.prefix(200))")
        XCTAssertFalse(pageText.contains("TOP-SECRET"), "the private note leaked into the PDF")
        let links = page.annotations.filter { $0.type == "Link" }
        XCTAssertFalse(links.isEmpty, "the PDF must contain clickable links")
        let pageHeight = page.bounds(for: .mediaBox).height
        for link in links {
            XCTAssertEqual((link.url ?? (link.action as? PDFActionURL)?.url)?.absoluteString, "https://shop.example.com/ring")
            XCTAssertGreaterThan(link.bounds.midY, pageHeight / 2, "links belong to the first row, which is drawn in the upper half")
        }
    }

    func testManyRowsPaginateInPDF() throws {
        let library = try makeLibrary()
        let wishes = (1...40).map { library.addWish(title: "Желание \($0)", owner: .ours) }
        let data = WishlistExporter.pdf(heading: "Наш wishlist", rows: WishlistExporter.rows(for: wishes, media: library.media))
        XCTAssertGreaterThan(try XCTUnwrap(PDFDocument(data: data)).pageCount, 1)
    }

    // MARK: Scale

    func testThousandsOfItemsStayFastToQueryAndSearch() throws {
        let library = try makeLibrary()
        for i in 0..<3000 {
            let item = Trend(urlString: "https://example.com/\(i)", canonicalKey: "web:example.com/\(i)", platformRaw: "web")
            item.title = i % 7 == 0 ? "Танец на закате \(i)" : "Тренд \(i)"
            library.context.insert(item)
        }
        library.save()
        let started = Date()
        let all = try library.context.fetch(FetchDescriptor<Trend>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))
        let found = all.filter { SearchMatcher.matches(query: "закат танец", in: [$0.title, $0.summary, $0.note]) }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(all.count, 3000)
        XCTAssertEqual(found.count, 429)
        XCTAssertLessThan(elapsed, 2.0, "fetch + search over 3000 items took \(elapsed) s")
        XCTAssertNotNil(library.trend(key: "web:example.com/2999"))
    }
}
