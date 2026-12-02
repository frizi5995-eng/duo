import Foundation

/// Links saved from the system Share menu while Duo itself is not running.
///
/// The Share extension cannot open Duo's database safely (two processes, one SwiftData store), so it writes each link
/// as one small JSON file into a folder of the App Group container shared by the app and the extension. The file is
/// written atomically and flushed before the extension says "Сохранено", so a link survives the extension being
/// killed right after. Duo imports the folder when it becomes active and deletes a file only after the link is in
/// its own database. Without an App Group (the regular SideStore build) the inbox simply does not exist.
enum ShareInbox {

    struct Item: Codable, Equatable {
        var id: String
        /// The link (or the whole shared text that contains one).
        var text: String
        var createdAt: Date
    }

    static let baseGroupID = "group.app.duo.personal.408r38"

    /// The App Group identifier actually granted. SideStore and AltStore register the group under a team-specific
    /// name and list it in the bundle's Info.plist as `ALTAppGroups`; the plain identifier is the fallback for builds
    /// signed some other way (and the simulator).
    static var groupIdentifier: String {
        let listed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        return listed.first { $0.hasPrefix(baseGroupID) } ?? listed.first ?? baseGroupID
    }

    /// Folder of pending links, or nil when this build has no App Group.
    static func folder(fileManager: FileManager = .default) -> URL? {
        guard let container = fileManager.containerURL(forSecurityApplicationGroupIdentifier: groupIdentifier) else { return nil }
        let url = container.appendingPathComponent("ShareInbox", isDirectory: true)
        try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var isAvailable: Bool { folder() != nil }

    /// Writes one link durably. Returns false if it could not be stored (then the extension must say so).
    @discardableResult
    static func add(_ text: String, now: Date = Date(), to folder: URL) -> Bool {
        let item = Item(id: UUID().uuidString, text: text, createdAt: now)
        guard let data = try? JSONEncoder().encode(item) else { return false }
        let url = folder.appendingPathComponent("\(Int(now.timeIntervalSince1970 * 1000))-\(item.id).json")
        do {
            try data.write(to: url, options: [.atomic])
            // Make sure the bytes reach storage before the extension reports success and may be terminated.
            if let handle = try? FileHandle(forUpdating: url) { try? handle.synchronize(); try? handle.close() }
            return true
        } catch {
            return false
        }
    }

    /// Pending items, oldest first. Damaged files are skipped (and left in place for a later look).
    static func pending(in folder: URL) -> [(url: URL, item: Item)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url), let item = try? JSONDecoder().decode(Item.self, from: data) else { return nil }
                return (url, item)
            }
    }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    // MARK: Diagnostics

    /// The extension leaves a timestamp every time iOS starts it, so Duo can tell "not registered" (never ran) from
    /// "registered but failing". Not a link file: `pending` ignores it.
    static func markExtensionRun(in folder: URL, now: Date = Date()) {
        let url = folder.appendingPathComponent("extension-heartbeat.txt")
        try? Data(String(now.timeIntervalSince1970).utf8).write(to: url, options: [.atomic])
    }

    static func lastExtensionRun(in folder: URL) -> Date? {
        let url = folder.appendingPathComponent("extension-heartbeat.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8), let t = Double(text) else { return nil }
        return Date(timeIntervalSince1970: t)
    }
}
