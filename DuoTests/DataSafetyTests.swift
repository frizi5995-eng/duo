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
        XCTAssertEqual(DuoMigrationPlan.schemas.count, 1)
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
        let schema = Schema(versionedSchema: DuoSchemaV1.self)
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
