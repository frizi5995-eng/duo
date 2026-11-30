import XCTest
import SwiftData
import DuoCore
@testable import Duo

/// Saving from the Share menu: the shared inbox, its import into the library, and the time limit of the
/// Shortcuts action.
@MainActor
final class QuickSaveTests: XCTestCase {

    private var tempDir: URL!

    override func setUp() async throws {
        tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("duo-quick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func makeLibrary() throws -> Library {
        let schema = Schema(versionedSchema: CurrentSchema.self)
        let container = try ModelContainer(for: schema, migrationPlan: DuoMigrationPlan.self,
                                           configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
        let library = Library(container: container, media: MediaStore(directory: tempDir.appendingPathComponent("media")),
                              http: URLSessionHTTP(forcedOffline: true))
        library.usesSystemPreviews = false
        return library
    }

    func testInboxKeepsItemsInOrderUntilRemoved() {
        let inbox = tempDir.appendingPathComponent("inbox")
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        XCTAssertTrue(ShareInbox.add("https://vm.tiktok.com/ZMabc/", now: Date(timeIntervalSince1970: 1_800_000_000), to: inbox))
        XCTAssertTrue(ShareInbox.add("Look at this https://www.zara.com/lv/en/jacket-p02893704.html", now: Date(timeIntervalSince1970: 1_800_000_010), to: inbox))
        try? Data("not json".utf8).write(to: inbox.appendingPathComponent("0000-broken.json"))
        let pending = ShareInbox.pending(in: inbox)
        XCTAssertEqual(pending.map { $0.item.text }, ["https://vm.tiktok.com/ZMabc/", "Look at this https://www.zara.com/lv/en/jacket-p02893704.html"])
        ShareInbox.remove(pending[0].url)
        XCTAssertEqual(ShareInbox.pending(in: inbox).count, 1)
    }

    func testImportPutsLinksIntoTheRightSectionsOnceAndEmptiesTheInbox() throws {
        let library = try makeLibrary()
        let inbox = tempDir.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        ShareInbox.add("https://www.tiktok.com/@a/video/7000000000000000021", to: inbox)
        ShareInbox.add("Смотри https://www.amazon.de/dp/B0DKLGMX7R?th=1", to: inbox)
        ShareInbox.add("https://www.tripadvisor.com/Restaurant_Review-xyz", to: inbox)
        ShareInbox.add("https://m.tiktok.com/@a/video/7000000000000000021?_r=1", to: inbox)   // the same video again
        ShareInbox.add("no link in here", to: inbox)

        XCTAssertEqual(library.importShareInbox(folder: inbox), 3)
        XCTAssertEqual(try library.context.fetch(FetchDescriptor<Trend>()).count, 1)
        XCTAssertEqual(try library.context.fetch(FetchDescriptor<WishItem>()).count, 1)
        XCTAssertEqual(try library.context.fetch(FetchDescriptor<Idea>()).count, 1)
        XCTAssertTrue(ShareInbox.pending(in: inbox).isEmpty, "imported files must be removed")
        // Pending metadata: the preview is fetched later, the link is safe already.
        XCTAssertNil(try library.context.fetch(FetchDescriptor<Trend>()).first?.metadataFetchedAt)
        // Importing again finds nothing.
        XCTAssertEqual(library.importShareInbox(folder: inbox), 0)
    }

    func testNoAppGroupMeansNoInboxAndNothingHappens() throws {
        let library = try makeLibrary()
        XCTAssertEqual(library.importShareInbox(folder: nil), 0)
    }

    /// The Shortcuts action waits for the preview at most a few seconds, even when the network is slow.
    func testWaitStopsAtTheDeadlineWhileTheWorkGoesOn() async {
        final class Flag: @unchecked Sendable { var value = false }
        let finished = Flag()
        let slow = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            finished.value = true
        }
        let started = Date()
        let inTime = await FirstToFinish.wait(for: slow, atMost: 0.3)
        let waited = Date().timeIntervalSince(started)
        XCTAssertFalse(inTime)
        XCTAssertLessThan(waited, 1.5, "the wait did not stop at its deadline (\(waited) s)")
        XCTAssertFalse(finished.value, "the slow work must keep running in the background, not be awaited")
        await slow.value
        XCTAssertTrue(finished.value)

        let quick = Task { @MainActor in }
        let quickInTime = await FirstToFinish.wait(for: quick, atMost: 2)
        XCTAssertTrue(quickInTime)
    }
}
