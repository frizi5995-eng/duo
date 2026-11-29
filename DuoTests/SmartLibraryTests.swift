import XCTest
import SwiftData
import DuoCore
@testable import Duo

/// 1.2 behaviour of the library: refreshes never overwrite what the user typed, prices keep their history fields,
/// items join existing collections only on strong evidence, themes, and backups of the new fields.
@MainActor
final class SmartLibraryTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("duo-smart-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeLibrary(mediaFolder: String = "media") throws -> Library {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self,
                                           configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let library = Library(container: container, media: MediaStore(directory: tempDir.appendingPathComponent(mediaFolder, isDirectory: true)),
                              http: URLSessionHTTP(forcedOffline: true))
        library.usesSystemPreviews = false
        return library
    }

    private func plain(_ s: String?) -> String? { s?.replacingOccurrences(of: "\u{00A0}", with: " ") }

    private func trendMetadata() -> LinkMetadata {
        var md = LinkMetadata(title: "Site title", summary: "Snow day in Canazei #ski #winter", author: "anna")
        md.media.hashtags = ["ski", "winter"]
        md.media.music = "Let It Snow — Frank Sinatra"
        md.media.durationSeconds = 23
        md.media.place = "Canazei"
        return md
    }

    // MARK: Manual edits win

    func testRefreshNeverOverwritesManualEdits() throws {
        let library = try makeLibrary()
        let id = library.saveLink(URL(string: "https://www.tiktok.com/@a/video/7000000000000000011")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(library.trend(id: id))
        trend.title = "Наш вариант"
        trend.markEdited(.title)
        trend.categories = ["food"]
        trend.markEdited(.categories)

        library.apply(trendMetadata(), to: trend)
        XCTAssertEqual(trend.title, "Наш вариант", "a refresh replaced the title the user typed")
        XCTAssertEqual(trend.categories, ["food"], "a refresh replaced the categories the user chose")
        XCTAssertEqual(trend.summary, "Snow day in Canazei #ski #winter", "empty fields are still filled")
        XCTAssertEqual(trend.hashtags, ["ski", "winter"])
        XCTAssertEqual(trend.musicTitle, "Let It Snow — Frank Sinatra")
        XCTAssertEqual(trend.durationSeconds, 23)
        XCTAssertEqual(trend.placeName, "Canazei")

        // Without edit markers (an item from 1.1) a filled field also stays.
        let other = try XCTUnwrap(library.trend(id: library.saveLink(URL(string: "https://youtu.be/xCSifKKaw2M")!, to: .trends, fetch: false).itemID))
        other.title = "Из версии 1.1"
        library.apply(trendMetadata(), to: other)
        XCTAssertEqual(other.title, "Из версии 1.1")
        XCTAssertFalse(other.categories.isEmpty, "categories come from the words of the post")
    }

    func testEditedFieldsAreStoredAsWords() {
        var f = EditedFields(stored: nil)
        XCTAssertTrue(f.isEmpty)
        f.insert(.title); f.insert(.price)
        XCTAssertEqual(f.stored, "title price")
        XCTAssertEqual(EditedFields(stored: "price title unknown-later-field"), [.title, .price])
    }

    // MARK: Wishes

    private func productMetadata(price: Double, regular: Double? = nil) -> LinkMetadata {
        var md = LinkMetadata(title: "JPG Le Beau", siteName: "notino.co.uk")
        md.fullTitle = "Jean Paul Gaultier Le Beau eau de toilette for men"
        var p = ProductDetails()
        p.brand = "Jean Paul Gaultier"; p.size = "125 ml"; p.availability = .inStock
        p.price = PriceInfo(amount: price, regular: regular, currency: "GBP")
        md.product = p
        md.extraImages = [URL(string: "https://cdn.example/2.jpg")!]
        return md
    }

    func testWishGetsShortTitleFullTitleAndShopDetails() throws {
        let library = try makeLibrary()
        let id = library.saveLink(URL(string: "https://www.notino.co.uk/-/pd/JPG04036?utm_source=ig")!, to: .wishlist, fetch: false).itemID
        let wish = try XCTUnwrap(library.wish(id: id))
        XCTAssertEqual(wish.originalURLString, "https://www.notino.co.uk/-/pd/JPG04036?utm_source=ig", "the link as shared is kept")
        library.apply(productMetadata(price: 73.01, regular: 85.9), to: wish, updatePrice: false)
        XCTAssertEqual(wish.title, "JPG Le Beau")
        XCTAssertEqual(wish.fullTitle, "Jean Paul Gaultier Le Beau eau de toilette for men")
        XCTAssertEqual(plain(wish.priceText), "73,01 £")
        XCTAssertEqual(plain(wish.regularPriceText), "85,90 £")
        XCTAssertNotNil(wish.priceUpdatedAt)
        XCTAssertEqual(wish.brand, "Jean Paul Gaultier")
        XCTAssertEqual(wish.storeName, "notino.co.uk")
        XCTAssertEqual(wish.variantText, "125 ml")
        XCTAssertEqual(wish.availability, .inStock)
        XCTAssertEqual(wish.extraImages.count, 1)
    }

    func testPriceIsRefreshedOnlyOnRequestAndNeverOverAManualPrice() throws {
        let library = try makeLibrary()
        let id = library.saveLink(URL(string: "https://shop.example/p/1")!, to: .wishlist, fetch: false).itemID
        let wish = try XCTUnwrap(library.wish(id: id))
        library.apply(productMetadata(price: 73.01), to: wish, updatePrice: false)
        // An ordinary refresh keeps the stored price.
        library.apply(productMetadata(price: 60), to: wish, updatePrice: false)
        XCTAssertEqual(plain(wish.priceText), "73,01 £")
        // "Обновить цену" takes the new one.
        library.apply(productMetadata(price: 60), to: wish, updatePrice: true)
        XCTAssertEqual(plain(wish.priceText), "60 £")
        // A price typed by hand stays, even on a price refresh.
        wish.priceText = "55 £"; wish.markEdited(.price)
        library.apply(productMetadata(price: 70), to: wish, updatePrice: true)
        XCTAssertEqual(wish.priceText, "55 £")
    }

    func testLongTitleFromAnOlderVersionBecomesShort() throws {
        let library = try makeLibrary()
        let wish = library.addWish(title: "", owner: .partner)
        wish.editedFieldsRaw = nil
        wish.title = "Jean Paul Gaultier Le Beau eau de toilette for men"   // what 1.1 stored
        library.apply(productMetadata(price: 73.01), to: wish, updatePrice: false)
        XCTAssertEqual(wish.title, "JPG Le Beau")
        XCTAssertEqual(wish.fullTitle, "Jean Paul Gaultier Le Beau eau de toilette for men", "the long name is kept on the detail screen")
    }

    // MARK: Collections

    func testConfidentItemsJoinExistingCollectionsOnceAndDismissalSticks() throws {
        let library = try makeLibrary()
        let winter = try XCTUnwrap(library.collection(named: "Зима"))
        _ = library.collection(named: "Рецепты")
        let id = library.saveLink(URL(string: "https://www.tiktok.com/@a/video/7000000000000000012")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(library.trend(id: id))
        library.apply(trendMetadata(), to: trend)
        trend.title = "Snow day skiing"
        library.autoCollect(trend: trend)
        XCTAssertEqual(trend.collections.map { $0.name }, ["Зима"], "collections: \(trend.collections.map { $0.name })")

        // The user takes it out: it is never put back automatically, and not suggested again.
        library.toggle(winter, for: trend)
        library.autoCollect(trend: trend)
        XCTAssertTrue(trend.collections.isEmpty)
        XCTAssertFalse(library.collectionMatches(for: trend).contains { $0.id == winter.id })
        // Adding it back by hand is always possible.
        library.toggle(winter, for: trend)
        XCTAssertEqual(trend.collections.count, 1)
        XCTAssertEqual(library.allCollections().count, 2, "no collection was created automatically")
    }

    func testWeakMatchIsOnlySuggested() throws {
        let library = try makeLibrary()
        _ = library.collection(named: "Зима")
        let id = library.saveLink(URL(string: "https://www.tiktok.com/@a/video/7000000000000000013")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(library.trend(id: id))
        trend.title = "Winter walk"
        library.autoCollect(trend: trend)
        XCTAssertTrue(trend.collections.isEmpty)
        XCTAssertEqual(library.collectionMatches(for: trend).first?.confident, false)
    }

    func testCollectionThemeAutomaticAndManual() throws {
        let library = try makeLibrary()
        let c = try XCTUnwrap(library.collection(named: "Италия зимой"))
        XCTAssertEqual(library.theme(of: c), .winter)
        library.setTheme(.autumn, for: c)
        XCTAssertEqual(library.theme(of: c), .autumn)
        _ = library.rename(c, to: "Летнее путешествие")
        XCTAssertEqual(library.theme(of: c), .autumn, "a theme chosen by hand never changes by itself")
        library.setTheme(.auto, for: c)
        XCTAssertNil(c.themeRaw)
        XCTAssertEqual(library.theme(of: c), .summer)
        XCTAssertEqual(library.theme(of: try XCTUnwrap(library.collection(named: "Подарки"))), .neutral)
    }

    // MARK: Backup of the new fields

    func testBackupKeepsTheNewFields() async throws {
        let source = try makeLibrary(mediaFolder: "a")
        let c = try XCTUnwrap(source.collection(named: "Зима"))
        source.setTheme(.christmas, for: c)
        let tid = source.saveLink(URL(string: "https://vm.tiktok.com/ZMabc123/")!, to: .trends, fetch: false).itemID
        let trend = try XCTUnwrap(source.trend(id: tid))
        source.apply(trendMetadata(), to: trend)
        trend.markEdited(.title)
        trend.dismissedCollectionIDs = [c.id]
        let wid = source.saveLink(URL(string: "https://shop.example/p/2")!, to: .wishlist, fetch: false).itemID
        let wish = try XCTUnwrap(source.wish(id: wid))
        source.apply(productMetadata(price: 73.01, regular: 85.9), to: wish, updatePrice: false)
        source.save()

        let file = try await BackupService.export(library: source)
        defer { try? FileManager.default.removeItem(at: file) }
        let target = try makeLibrary(mediaFolder: "b")
        _ = try await BackupService.restore(from: file, library: target)

        let t = try XCTUnwrap(target.trend(id: tid))
        XCTAssertEqual(t.hashtags, ["ski", "winter"])
        XCTAssertEqual(t.musicTitle, "Let It Snow — Frank Sinatra")
        XCTAssertEqual(t.durationSeconds, 23)
        XCTAssertEqual(t.placeName, "Canazei")
        XCTAssertEqual(t.edited, [.title])
        XCTAssertEqual(t.dismissedCollectionIDs, [c.id])
        let w = try XCTUnwrap(target.wish(id: wid))
        XCTAssertEqual(w.fullTitle, wish.fullTitle)
        XCTAssertEqual(w.brand, "Jean Paul Gaultier")
        XCTAssertEqual(w.regularPriceText, wish.regularPriceText)
        XCTAssertEqual(w.priceUpdatedAt?.timeIntervalSince1970 ?? 0, wish.priceUpdatedAt?.timeIntervalSince1970 ?? -1, accuracy: 1)
        XCTAssertEqual(w.extraImageURLs, wish.extraImageURLs)
        XCTAssertEqual(target.allCollections().first?.themeRaw, "christmas")
    }
}
