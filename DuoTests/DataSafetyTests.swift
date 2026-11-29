import XCTest
import SwiftData
@testable import Duo

/// Guards against the two ways an update can lose data: an accidental schema change and an unsafe store opening.
@MainActor
final class DataSafetyTests: XCTestCase {

    private var tempDir: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("duo-safety-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        suiteName = "duo-safety-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: Schema V1 is frozen

    /// Schema V1 is what installed copies of 1.0.0 and 1.1.0 store. If this test fails, a property of a V1 model
    /// was added, renamed or removed: put the change into a new DuoSchemaV2 with a migration stage instead.
    func testSchemaV1IsUnchanged() {
        let expected: [String: [String]] = [
            "ItemCollection": ["createdAt", "id", "ideas", "name", "trends"],
            "Trend": ["aiAnalyzedAt", "aiSummary", "attachmentIsVideo", "attachmentName", "author", "canonicalKey", "categories",
                      "collections", "createdAt", "filmedAt", "id", "imageName", "isFilmed", "isUnavailable", "metadataFetchedAt",
                      "note", "platformRaw", "summary", "title", "urlString"],
            "WishItem": ["canonicalKey", "createdAt", "details", "id", "imageName", "metadataFetchedAt", "note", "ownerRaw",
                         "priceText", "priority", "statusRaw", "title", "urlString"],
            "Idea": ["canonicalKey", "collections", "createdAt", "details", "doneAt", "id", "imageName", "isDone",
                     "metadataFetchedAt", "title", "urlString"],
        ]
        let schema = Schema(versionedSchema: DuoSchemaV1.self)
        var actual: [String: [String]] = [:]
        for entity in schema.entities {
            actual[entity.name] = (entity.attributes.map { $0.name } + entity.relationships.map { $0.name }).sorted()
        }
        XCTAssertEqual(actual, expected, "Schema V1 changed. Actual fingerprint: \(actual.sorted { $0.key < $1.key })")
        XCTAssertEqual(DuoSchemaV1.versionIdentifier, Schema.Version(1, 0, 0))
        XCTAssertEqual(DuoMigrationPlan.schemas.count, 2)
    }

    /// Schema V2 is what 1.2.0 stores. Same rule: once released, never change it — add a V3.
    func testSchemaV2IsUnchanged() {
        let expected: [String: [String]] = [
            "ItemCollection": ["createdAt", "id", "ideas", "name", "themeRaw", "trends"],
            "Trend": ["aiAnalyzedAt", "aiSummary", "attachmentIsVideo", "attachmentName", "author", "canonicalKey", "categories",
                      "collections", "createdAt", "dismissedCollectionIDs", "durationSeconds", "editedFieldsRaw", "filmedAt",
                      "hashtags", "id", "imageName", "isFilmed", "isUnavailable", "metadataFetchedAt", "musicTitle", "note",
                      "originalURLString", "placeName", "platformRaw", "summary", "title", "urlString"],
            "WishItem": ["availabilityRaw", "brand", "canonicalKey", "colorText", "createdAt", "details", "editedFieldsRaw",
                         "extraImageURLs", "fullTitle", "id", "imageName", "metadataFetchedAt", "note", "originalURLString",
                         "ownerRaw", "priceText", "priceUpdatedAt", "priority", "regularPriceText", "sizeText", "statusRaw",
                         "storeName", "title", "urlString"],
            "Idea": ["canonicalKey", "collections", "createdAt", "details", "dismissedCollectionIDs", "doneAt", "editedFieldsRaw",
                     "id", "imageName", "isDone", "metadataFetchedAt", "originalURLString", "title", "urlString"],
        ]
        let schema = Schema(versionedSchema: DuoSchemaV2.self)
        var actual: [String: [String]] = [:]
        for entity in schema.entities {
            actual[entity.name] = (entity.attributes.map { $0.name } + entity.relationships.map { $0.name }).sorted()
        }
        XCTAssertEqual(actual, expected, "Schema V2 changed. Actual fingerprint: \(actual.sorted { $0.key < $1.key })")
        // Every property added in V2 must be optional, so that rows written by 1.0/1.1 stay valid.
        let v1 = Schema(versionedSchema: DuoSchemaV1.self)
        for entity in schema.entities {
            let old = Set(v1.entities.first { $0.name == entity.name }?.attributes.map { $0.name } ?? [])
            for attribute in entity.attributes where !old.contains(attribute.name) {
                XCTAssertTrue(attribute.isOptional, "\(entity.name).\(attribute.name) is new in V2 and must be optional")
            }
        }
    }

    /// The real upgrade path: a store written with schema V1 (1.0/1.1) is opened by this build through the
    /// migration plan. Every record, relationship and field must survive; new fields start empty.
    func testStoreWrittenByV1MigratesToV2WithoutLosingAnything() throws {
        let storeURL = tempDir.appendingPathComponent("duo.store")
        let created = Date(timeIntervalSince1970: 1_790_000_000)
        do {
            let v1 = Schema(versionedSchema: DuoSchemaV1.self)
            let container = try ModelContainer(for: v1, configurations: [ModelConfiguration(schema: v1, url: storeURL)])
            let context = ModelContext(container)
            let italy = DuoSchemaV1.ItemCollection(id: "c1", name: "Италия 2026", createdAt: created)
            context.insert(italy)
            let trend = DuoSchemaV1.Trend(id: "t1", urlString: "https://www.tiktok.com/@a/video/7000000000000000001",
                                          canonicalKey: "tiktok:7000000000000000001", platformRaw: "tiktok", createdAt: created)
            trend.title = "Снежный ангел"; trend.summary = "Съёмка сверху #winter"; trend.author = "Anna"; trend.note = "личное"
            trend.categories = ["couple"]; trend.imageName = "cover.jpg"; trend.isFilmed = true; trend.filmedAt = created
            trend.attachmentName = "clip.mov"; trend.attachmentIsVideo = true; trend.metadataFetchedAt = created
            context.insert(trend)
            trend.collections = [italy]
            let wish = DuoSchemaV1.WishItem(id: "w1", title: "Кольцо", ownerRaw: "partner", urlString: "https://shop.example/ring",
                                            canonicalKey: "web:shop.example/ring", createdAt: created)
            wish.priceText = "129 €"; wish.details = "16 размер"; wish.note = "сюрприз"; wish.priority = 2; wish.statusRaw = "bought"
            context.insert(wish)
            let idea = DuoSchemaV1.Idea(id: "i1", title: "Каток", createdAt: created)
            idea.details = "в субботу"; idea.isDone = true; idea.doneAt = created
            context.insert(idea)
            idea.collections = [italy]
            try context.save()
        }

        let v2 = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: v2, migrationPlan: DuoMigrationPlan.self,
                                           configurations: [ModelConfiguration(schema: v2, url: storeURL)])
        let context = container.mainContext
        let trend = try XCTUnwrap(try context.fetch(FetchDescriptor<Trend>()).first)
        XCTAssertEqual(trend.id, "t1")
        XCTAssertEqual(trend.title, "Снежный ангел")
        XCTAssertEqual(trend.summary, "Съёмка сверху #winter")
        XCTAssertEqual(trend.author, "Anna")
        XCTAssertEqual(trend.note, "личное")
        XCTAssertEqual(trend.categories, ["couple"])
        XCTAssertEqual(trend.imageName, "cover.jpg")
        XCTAssertEqual(trend.attachmentName, "clip.mov")
        XCTAssertTrue(trend.isFilmed)
        XCTAssertEqual(trend.createdAt, created)
        XCTAssertEqual(trend.collections.map { $0.name }, ["Италия 2026"])
        XCTAssertNil(trend.hashtags)
        XCTAssertNil(trend.editedFieldsRaw)
        let wish = try XCTUnwrap(try context.fetch(FetchDescriptor<WishItem>()).first)
        XCTAssertEqual([wish.title, wish.priceText, wish.details, wish.note, wish.statusRaw, wish.ownerRaw],
                       ["Кольцо", "129 €", "16 размер", "сюрприз", "bought", "partner"])
        XCTAssertEqual(wish.priority, 2)
        XCTAssertNil(wish.fullTitle)
        XCTAssertNil(wish.priceUpdatedAt)
        let idea = try XCTUnwrap(try context.fetch(FetchDescriptor<Idea>()).first)
        XCTAssertEqual(idea.details, "в субботу")
        XCTAssertTrue(idea.isDone)
        XCTAssertEqual(idea.collections.map { $0.id }, ["c1"])
        let collection = try XCTUnwrap(try context.fetch(FetchDescriptor<ItemCollection>()).first)
        XCTAssertEqual(collection.trends.count, 1)
        XCTAssertEqual(collection.ideas.count, 1)
        XCTAssertNil(collection.themeRaw)

        // The migrated store accepts the new fields.
        wish.fullTitle = "Moonstone ring, sterling silver"; collection.themeRaw = "winter"
        try context.save()
    }

    // MARK: Snapshot before an update

    private func writeFakeStore(_ contents: String) throws {
        for suffix in ["", "-wal", "-shm"] {
            try Data((contents + suffix).utf8).write(to: tempDir.appendingPathComponent("duo.store" + suffix))
        }
    }

    func testNewInstallMakesNoSnapshot() {
        XCTAssertNil(StoreGuard.snapshotIfBuildChanged(directory: tempDir, currentBuild: "2", defaults: defaults))
        XCTAssertTrue(StoreGuard.snapshots(in: tempDir).isEmpty)
    }

    func testFirstLaunchOfNewBuildCopiesTheStoreAndLeavesItUntouched() throws {
        try writeFakeStore("data from 1.0.0")
        // A store written by 1.0.0 has no build recorded.
        let snapshot = try XCTUnwrap(StoreGuard.snapshotIfBuildChanged(directory: tempDir, currentBuild: "2", defaults: defaults))
        XCTAssertTrue(snapshot.lastPathComponent.hasSuffix("-build1"))
        for suffix in ["", "-wal", "-shm"] {
            let copy = try String(contentsOf: snapshot.appendingPathComponent("duo.store" + suffix), encoding: .utf8)
            XCTAssertEqual(copy, "data from 1.0.0" + suffix)
            let live = try String(contentsOf: tempDir.appendingPathComponent("duo.store" + suffix), encoding: .utf8)
            XCTAssertEqual(live, "data from 1.0.0" + suffix, "the live store must not change")
        }
        StoreGuard.markOpened(build: "2", defaults: defaults)
        XCTAssertNil(StoreGuard.snapshotIfBuildChanged(directory: tempDir, currentBuild: "2", defaults: defaults),
                     "the same build must not copy the store on every launch")
    }

    func testOnlyTheNewestFiveSnapshotsAreKept() throws {
        try writeFakeStore("v")
        var made: [URL] = []
        for build in 2...8 {
            let date = Date(timeIntervalSince1970: 1_800_000_000 + Double(build) * 60)
            if let s = StoreGuard.snapshotIfBuildChanged(directory: tempDir, currentBuild: "\(build)", defaults: defaults, now: date) { made.append(s) }
            StoreGuard.markOpened(build: "\(build)", defaults: defaults)
        }
        XCTAssertEqual(made.count, 7)
        let kept = StoreGuard.snapshots(in: tempDir)
        XCTAssertEqual(kept.count, StoreGuard.maxSnapshots)
        XCTAssertEqual(kept.map { $0.lastPathComponent }, made.suffix(5).reversed().map { $0.lastPathComponent })
        XCTAssertEqual(try String(contentsOf: tempDir.appendingPathComponent("duo.store"), encoding: .utf8), "v")
    }

    /// The snapshot is a real, openable copy of the database — not just bytes.
    func testSnapshotOfARealStoreOpensWithAllData() throws {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let storeURL = tempDir.appendingPathComponent("duo.store")
        var trendID = ""
        do {
            let container = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self,
                                               configurations: [ModelConfiguration(schema: schema, url: storeURL)])
            let library = Library(container: container, media: MediaStore(directory: tempDir.appendingPathComponent("media")),
                                  http: URLSessionHTTP(forcedOffline: true))
            trendID = library.saveLink(URL(string: "https://youtu.be/xCSifKKaw2M")!, to: .trends, fetch: false).itemID
            library.trend(id: trendID)?.note = "до обновления"
            library.addWish(title: "Кольцо", owner: .partner)
            if let c = library.collection(named: "Италия 2026"), let t = library.trend(id: trendID) { library.toggle(c, for: t) }
            library.save()
        }
        let snapshot = try XCTUnwrap(StoreGuard.snapshotIfBuildChanged(directory: tempDir, currentBuild: "2", defaults: defaults))
        let copy = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self,
                                      configurations: [ModelConfiguration(schema: schema, url: snapshot.appendingPathComponent("duo.store"))])
        let trends = try copy.mainContext.fetch(FetchDescriptor<Trend>())
        XCTAssertEqual(trends.count, 1)
        XCTAssertEqual(trends.first?.id, trendID)
        XCTAssertEqual(trends.first?.note, "до обновления")
        XCTAssertEqual(trends.first?.collections.map { $0.name }, ["Италия 2026"])
        XCTAssertEqual(try copy.mainContext.fetch(FetchDescriptor<WishItem>()).first?.title, "Кольцо")
    }

    // MARK: Leftovers of the removed AI module

    func testLegacyCleanupRemovesOnlyAISettings() {
        defaults.set("claude-x", forKey: "aiModel")
        defaults.set(true, forKey: "aiAutomatic")
        defaults.set("ideas", forKey: "lastSection")
        LegacyCleanup.run(defaults: defaults)
        XCTAssertNil(defaults.object(forKey: "aiModel"))
        XCTAssertNil(defaults.object(forKey: "aiAutomatic"))
        XCTAssertEqual(defaults.string(forKey: "lastSection"), "ideas")
    }
}
