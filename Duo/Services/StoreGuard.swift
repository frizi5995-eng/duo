import Foundation
import Security

/// Protects the database across app updates.
///
/// Rules:
/// - Before a new build opens the store for the first time, the store files are copied to
///   `Application Support/Duo/StoreSnapshots/<date>-build<old>/`. SQLite files are copied while closed,
///   so the copy is consistent. Only the five newest snapshots are kept; the live store is never touched here.
/// - If the store cannot be opened, the app shows a recovery screen instead of starting with an empty library.
///   Nothing on disk is deleted or overwritten — not the store, not the snapshots, not the photos and videos.
enum StoreGuard {
    static let storeFileName = "duo.store"
    static let maxSnapshots = 5
    private static let lastOpenedBuildKey = "storeLastOpenedBuild"

    /// The store itself plus SQLite's companion files.
    static func storeFiles(in directory: URL) -> [URL] {
        ["", "-wal", "-shm"].map { directory.appendingPathComponent(storeFileName + $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func snapshotsDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent("StoreSnapshots", isDirectory: true)
    }

    /// Snapshot folders, newest first.
    static func snapshots(in directory: URL) -> [URL] {
        let root = snapshotsDirectory(in: directory)
        let items = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.hasDirectoryPath }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Call before opening the store. Returns the snapshot folder when one was made.
    @discardableResult
    static func snapshotIfBuildChanged(directory: URL, currentBuild: String, defaults: UserDefaults = .standard,
                                       now: Date = Date()) -> URL? {
        let previous = defaults.string(forKey: lastOpenedBuildKey)
        let files = storeFiles(in: directory)
        // A brand-new install has nothing to protect. A store written by 1.0.0 has no build recorded yet.
        guard !files.isEmpty, previous != currentBuild else { return nil }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let name = "\(formatter.string(from: now))-build\(previous ?? "1")"
        let target = snapshotsDirectory(in: directory).appendingPathComponent(name, isDirectory: true)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: target, withIntermediateDirectories: true)
            for file in files {
                try fm.copyItem(at: file, to: target.appendingPathComponent(file.lastPathComponent))
            }
        } catch {
            // A failed snapshot must never block the app; the live store stays exactly as it was.
            try? fm.removeItem(at: target)
            return nil
        }
        // Keep the newest few. Older snapshots are copies of older states, never the live data.
        for old in snapshots(in: directory).dropFirst(maxSnapshots) {
            try? fm.removeItem(at: old)
        }
        return target
    }

    /// Call after the store opened successfully.
    static func markOpened(build: String, defaults: UserDefaults = .standard) {
        defaults.set(build, forKey: lastOpenedBuildKey)
    }

    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    /// Date of the newest automatic snapshot, for the settings screen.
    static func newestSnapshotDate(in directory: URL) -> Date? {
        guard let newest = snapshots(in: directory).first else { return nil }
        return (try? newest.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }
}

/// Things 1.0.0 left behind that 1.1.0 no longer uses. Removing them touches no user content.
enum LegacyCleanup {
    static func run(defaults: UserDefaults = .standard) {
        // The optional AI module is gone: drop its settings and any API key saved in the Keychain.
        defaults.removeObject(forKey: "aiModel")
        defaults.removeObject(forKey: "aiAutomatic")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "app.duo.personal.ai",
        ]
        SecItemDelete(query as CFDictionary)
    }
}
