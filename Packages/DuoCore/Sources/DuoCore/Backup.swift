import Foundation

// A Duo backup is one file: everything the user saved plus the pictures and videos it refers to.
//
//   "DUOBACKUP1\n" | 8-byte big-endian manifest length | manifest JSON | media bytes, in manifest order
//
// The format is deliberately boring so that a newer app version can always read an older backup.

public struct BackupManifest: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var createdAt: Date
    public var appVersion: String
    public var collections: [CollectionDTO]
    public var trends: [TrendDTO]
    public var wishes: [WishDTO]
    public var ideas: [IdeaDTO]
    public var media: [MediaEntry]
    /// Added in 1.1.0. Optional, so 1.0.0 backups (without it) still read fine.
    public var partnerName: String?

    public init(formatVersion: Int = BackupArchive.currentFormatVersion, createdAt: Date, appVersion: String,
                collections: [CollectionDTO], trends: [TrendDTO], wishes: [WishDTO], ideas: [IdeaDTO], media: [MediaEntry] = [],
                partnerName: String? = nil) {
        self.formatVersion = formatVersion; self.createdAt = createdAt; self.appVersion = appVersion
        self.collections = collections; self.trends = trends; self.wishes = wishes; self.ideas = ideas; self.media = media
        self.partnerName = partnerName
    }

    public struct MediaEntry: Codable, Equatable, Sendable {
        public var name: String
        public var size: Int
        public init(name: String, size: Int) { self.name = name; self.size = size }
    }

    public struct CollectionDTO: Codable, Equatable, Sendable {
        public var id: String
        public var name: String
        public var createdAt: Date
        /// 1.2: chosen theme (nil = automatic). Optional, so 1.0/1.1 backups still decode.
        public var themeRaw: String?
        public init(id: String, name: String, createdAt: Date) { self.id = id; self.name = name; self.createdAt = createdAt }
    }

    public struct TrendDTO: Codable, Equatable, Sendable {
        public var id: String
        public var urlString: String
        public var canonicalKey: String
        public var platform: String
        public var title: String
        public var summary: String
        public var author: String
        public var note: String
        public var aiSummary: String
        public var aiAnalyzedAt: Date?
        public var categories: [String]
        public var imageName: String?
        public var isFilmed: Bool
        public var filmedAt: Date?
        public var attachmentName: String?
        public var attachmentIsVideo: Bool
        public var isUnavailable: Bool
        public var metadataFetchedAt: Date?
        public var createdAt: Date
        public var collectionIDs: [String]
        // 1.2 (all optional: older backups decode, older versions ignore them)
        public var originalURLString: String?
        public var hashtags: [String]?
        public var musicTitle: String?
        public var durationSeconds: Int?
        public var placeName: String?
        public var editedFields: String?
        public var dismissedCollectionIDs: [String]?

        public init(id: String, urlString: String, canonicalKey: String, platform: String, title: String, summary: String,
                    author: String, note: String, aiSummary: String, aiAnalyzedAt: Date?, categories: [String], imageName: String?,
                    isFilmed: Bool, filmedAt: Date?, attachmentName: String?, attachmentIsVideo: Bool, isUnavailable: Bool,
                    metadataFetchedAt: Date?, createdAt: Date, collectionIDs: [String]) {
            self.id = id; self.urlString = urlString; self.canonicalKey = canonicalKey; self.platform = platform
            self.title = title; self.summary = summary; self.author = author; self.note = note
            self.aiSummary = aiSummary; self.aiAnalyzedAt = aiAnalyzedAt; self.categories = categories
            self.imageName = imageName; self.isFilmed = isFilmed; self.filmedAt = filmedAt
            self.attachmentName = attachmentName; self.attachmentIsVideo = attachmentIsVideo
            self.isUnavailable = isUnavailable; self.metadataFetchedAt = metadataFetchedAt
            self.createdAt = createdAt; self.collectionIDs = collectionIDs
        }
    }

    public struct WishDTO: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var owner: String
        public var priceText: String
        public var urlString: String
        public var canonicalKey: String
        public var details: String
        public var note: String
        public var priority: Int
        public var status: String
        public var imageName: String?
        public var metadataFetchedAt: Date?
        public var createdAt: Date
        // 1.2
        public var originalURLString: String?
        public var fullTitle: String?
        public var brand: String?
        public var storeName: String?
        public var colorText: String?
        public var sizeText: String?
        public var availability: String?
        public var regularPriceText: String?
        public var priceUpdatedAt: Date?
        public var extraImageURLs: [String]?
        public var editedFields: String?

        public init(id: String, title: String, owner: String, priceText: String, urlString: String, canonicalKey: String,
                    details: String, note: String, priority: Int, status: String, imageName: String?,
                    metadataFetchedAt: Date?, createdAt: Date) {
            self.id = id; self.title = title; self.owner = owner; self.priceText = priceText
            self.urlString = urlString; self.canonicalKey = canonicalKey; self.details = details; self.note = note
            self.priority = priority; self.status = status; self.imageName = imageName
            self.metadataFetchedAt = metadataFetchedAt; self.createdAt = createdAt
        }
    }

    public struct IdeaDTO: Codable, Equatable, Sendable {
        public var id: String
        public var title: String
        public var details: String
        public var urlString: String
        public var canonicalKey: String
        public var imageName: String?
        public var isDone: Bool
        public var doneAt: Date?
        public var metadataFetchedAt: Date?
        public var createdAt: Date
        public var collectionIDs: [String]
        // 1.2
        public var originalURLString: String?
        public var editedFields: String?
        public var dismissedCollectionIDs: [String]?

        public init(id: String, title: String, details: String, urlString: String, canonicalKey: String, imageName: String?,
                    isDone: Bool, doneAt: Date?, metadataFetchedAt: Date?, createdAt: Date, collectionIDs: [String]) {
            self.id = id; self.title = title; self.details = details; self.urlString = urlString
            self.canonicalKey = canonicalKey; self.imageName = imageName; self.isDone = isDone; self.doneAt = doneAt
            self.metadataFetchedAt = metadataFetchedAt; self.createdAt = createdAt; self.collectionIDs = collectionIDs
        }
    }
}

public enum BackupError: Error, Equatable {
    case notABackup
    case unsupportedVersion(Int)
    case corrupted
    case unsafeMediaName(String)
}

public enum BackupArchive {
    public static let currentFormatVersion = 1
    public static let fileExtension = "duobackup"
    static let magic = Data("DUOBACKUP1\n".utf8)
    static let chunk = 1 << 20

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Media names are generated by the app (`<uuid>.<ext>`); anything else in a backup file is refused.
    public static func isSafeMediaName(_ name: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return !name.isEmpty && name.count <= 120 && !name.hasPrefix(".") && !name.contains("..")
            && name.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Writes the backup. `media` in the manifest is rebuilt from the files that actually exist in `mediaDirectory`.
    @discardableResult
    public static func write(manifest input: BackupManifest, mediaNames: [String], mediaDirectory: URL, to destination: URL) throws -> BackupManifest {
        let fm = FileManager.default
        var manifest = input
        var entries: [BackupManifest.MediaEntry] = []
        var seen = Set<String>()
        for name in mediaNames where isSafeMediaName(name) && !seen.contains(name) {
            seen.insert(name)
            let url = mediaDirectory.appendingPathComponent(name)
            guard let size = fileSize(url) else { continue }
            entries.append(.init(name: name, size: size))
        }
        manifest.media = entries
        let json = try encoder().encode(manifest)

        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        guard fm.createFile(atPath: destination.path, contents: nil) else { throw BackupError.corrupted }
        let out = try FileHandle(forWritingTo: destination)
        defer { try? out.close() }
        try out.write(contentsOf: magic)
        var length = UInt64(json.count).bigEndian
        try out.write(contentsOf: Data(bytes: &length, count: 8))
        try out.write(contentsOf: json)
        for entry in entries {
            let reader = try FileHandle(forReadingFrom: mediaDirectory.appendingPathComponent(entry.name))
            defer { try? reader.close() }
            var remaining = entry.size
            while remaining > 0 {
                guard let data = try reader.read(upToCount: min(chunk, remaining)), !data.isEmpty else { throw BackupError.corrupted }
                try out.write(contentsOf: data)
                remaining -= data.count
            }
        }
        return manifest
    }

    public static func fileSize(_ url: URL) -> Int? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path), let raw = attrs[.size] else { return nil }
        if let n = raw as? NSNumber { return n.intValue }
        if let n = raw as? Int { return n }
        if let n = raw as? UInt64 { return Int(n) }
        return nil
    }

    /// Reads only the manifest (to show what a backup contains before restoring it).
    public static func readManifest(from source: URL) throws -> BackupManifest {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        return try readHeader(input).manifest
    }

    /// Reads the manifest and extracts every media file into `directory`.
    public static func read(from source: URL, extractingMediaTo directory: URL) throws -> BackupManifest {
        let fm = FileManager.default
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let manifest = try readHeader(input).manifest
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in manifest.media {
            guard isSafeMediaName(entry.name) else { throw BackupError.unsafeMediaName(entry.name) }
            guard entry.size >= 0 else { throw BackupError.corrupted }
            let target = directory.appendingPathComponent(entry.name)
            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            guard fm.createFile(atPath: target.path, contents: nil) else { throw BackupError.corrupted }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            var remaining = entry.size
            while remaining > 0 {
                guard let data = try input.read(upToCount: min(chunk, remaining)), !data.isEmpty else { throw BackupError.corrupted }
                try out.write(contentsOf: data)
                remaining -= data.count
            }
        }
        return manifest
    }

    private static func readHeader(_ input: FileHandle) throws -> (manifest: BackupManifest, bodyOffset: UInt64) {
        guard let head = try input.read(upToCount: magic.count), head == magic else { throw BackupError.notABackup }
        guard let lengthData = try input.read(upToCount: 8), lengthData.count == 8 else { throw BackupError.corrupted }
        var length: UInt64 = 0
        for byte in lengthData { length = (length << 8) | UInt64(byte) }
        guard length > 0, length < 256 * 1024 * 1024 else { throw BackupError.corrupted }
        guard let json = try input.read(upToCount: Int(length)), json.count == Int(length) else { throw BackupError.corrupted }
        let manifest: BackupManifest
        do { manifest = try decoder().decode(BackupManifest.self, from: json) } catch { throw BackupError.corrupted }
        guard manifest.formatVersion <= currentFormatVersion else { throw BackupError.unsupportedVersion(manifest.formatVersion) }
        return (manifest, UInt64(magic.count) + 8 + length)
    }
}
