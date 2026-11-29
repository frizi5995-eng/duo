import Foundation
import SwiftData
import DuoCore

struct RestoreSummary: Equatable {
    var trends = 0, wishes = 0, ideas = 0, collections = 0, skipped = 0
    var total: Int { trends + wishes + ideas }
}

/// Backup = one `.duobackup` file with all records and media. Restoring merges: what is already in the
/// library (same id or same link) is left untouched, everything else is added.
@MainActor
enum BackupService {

    static func makeFileName(date: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm"
        return "Duo-\(f.string(from: date)).\(BackupArchive.fileExtension)"
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// Writes a backup into the temporary directory and returns its URL.
    static func export(library: Library) async throws -> URL {
        let context = library.context
        let collections = (try? context.fetch(FetchDescriptor<ItemCollection>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let trends = (try? context.fetch(FetchDescriptor<Trend>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let wishes = (try? context.fetch(FetchDescriptor<WishItem>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        let ideas = (try? context.fetch(FetchDescriptor<Idea>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []

        var mediaNames: [String] = []
        let media = library.media
        func track(_ name: String?) { mediaNames.append(contentsOf: media.fileNames(for: name)) }

        let manifest = BackupManifest(
            createdAt: .now, appVersion: appVersion,
            collections: collections.map { c in
                var dto = BackupManifest.CollectionDTO(id: c.id, name: c.name, createdAt: c.createdAt)
                dto.themeRaw = c.themeRaw
                return dto
            },
            trends: trends.map { t in
                track(t.imageName); track(t.attachmentName)
                var dto = BackupManifest.TrendDTO(
                    id: t.id, urlString: t.urlString, canonicalKey: t.canonicalKey, platform: t.platformRaw, title: t.title,
                    summary: t.summary, author: t.author, note: t.note, aiSummary: t.aiSummary, aiAnalyzedAt: t.aiAnalyzedAt,
                    categories: t.categories, imageName: t.imageName, isFilmed: t.isFilmed, filmedAt: t.filmedAt,
                    attachmentName: t.attachmentName, attachmentIsVideo: t.attachmentIsVideo, isUnavailable: t.isUnavailable,
                    metadataFetchedAt: t.metadataFetchedAt, createdAt: t.createdAt, collectionIDs: t.collections.map { $0.id })
                dto.originalURLString = t.originalURLString; dto.hashtags = t.hashtags; dto.musicTitle = t.musicTitle
                dto.durationSeconds = t.durationSeconds; dto.placeName = t.placeName; dto.editedFields = t.editedFieldsRaw
                dto.dismissedCollectionIDs = t.dismissedCollectionIDs
                return dto
            },
            wishes: wishes.map { w in
                track(w.imageName)
                var dto = BackupManifest.WishDTO(
                    id: w.id, title: w.title, owner: w.ownerRaw, priceText: w.priceText, urlString: w.urlString,
                    canonicalKey: w.canonicalKey, details: w.details, note: w.note, priority: w.priority, status: w.statusRaw,
                    imageName: w.imageName, metadataFetchedAt: w.metadataFetchedAt, createdAt: w.createdAt)
                dto.originalURLString = w.originalURLString; dto.fullTitle = w.fullTitle; dto.brand = w.brand
                dto.storeName = w.storeName; dto.colorText = w.colorText; dto.sizeText = w.sizeText
                dto.availability = w.availabilityRaw; dto.regularPriceText = w.regularPriceText; dto.priceUpdatedAt = w.priceUpdatedAt
                dto.extraImageURLs = w.extraImageURLs; dto.editedFields = w.editedFieldsRaw
                return dto
            },
            ideas: ideas.map { i in
                track(i.imageName)
                var dto = BackupManifest.IdeaDTO(
                    id: i.id, title: i.title, details: i.details, urlString: i.urlString, canonicalKey: i.canonicalKey,
                    imageName: i.imageName, isDone: i.isDone, doneAt: i.doneAt, metadataFetchedAt: i.metadataFetchedAt,
                    createdAt: i.createdAt, collectionIDs: i.collections.map { $0.id })
                dto.originalURLString = i.originalURLString; dto.editedFields = i.editedFieldsRaw
                dto.dismissedCollectionIDs = i.dismissedCollectionIDs
                return dto
            },
            partnerName: Prefs.partnerName.isEmpty ? nil : Prefs.partnerName)

        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(makeFileName())
        let directory = media.directory
        let names = mediaNames
        _ = try await Task.detached(priority: .userInitiated) {
            try BackupArchive.write(manifest: manifest, mediaNames: names, mediaDirectory: directory, to: destination)
        }.value
        Prefs.lastBackupAt = .now
        return destination
    }

    /// Reads a backup file and merges it into the library.
    static func restore(from source: URL, library: Library) async throws -> RestoreSummary {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        // Media first goes to a staging folder; files are moved in only for records that are actually added.
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("duo-restore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        let manifest = try await Task.detached(priority: .userInitiated) {
            try BackupArchive.read(from: source, extractingMediaTo: staging)
        }.value

        let context = library.context
        let media = library.media
        var summary = RestoreSummary()

        func adopt(_ name: String?) -> String? {
            guard let name, BackupArchive.isSafeMediaName(name) else { return nil }
            let fm = FileManager.default
            for file in [name, MediaStore.thumbnailName(for: name)] {
                let from = staging.appendingPathComponent(file)
                let to = media.url(for: file)
                if fm.fileExists(atPath: from.path), !fm.fileExists(atPath: to.path) { try? fm.moveItem(at: from, to: to) }
            }
            return media.exists(name) ? name : nil
        }

        var collectionByID: [String: ItemCollection] = [:]
        for existing in library.allCollections() { collectionByID[existing.id] = existing }
        for dto in manifest.collections where collectionByID[dto.id] == nil {
            // The same name under another id (created again after a reinstall) is the same collection.
            if let sameName = library.allCollections().first(where: { $0.name.compare(dto.name, options: [.caseInsensitive]) == .orderedSame }) {
                collectionByID[dto.id] = sameName
            } else {
                let created = ItemCollection(id: dto.id, name: dto.name, createdAt: dto.createdAt)
                created.themeRaw = dto.themeRaw
                context.insert(created)
                collectionByID[dto.id] = created
                summary.collections += 1
            }
        }

        for dto in manifest.trends {
            if library.trend(id: dto.id) != nil || library.trend(key: dto.canonicalKey) != nil { summary.skipped += 1; continue }
            let item = Trend(id: dto.id, urlString: dto.urlString, canonicalKey: dto.canonicalKey, platformRaw: dto.platform, createdAt: dto.createdAt)
            item.title = dto.title; item.summary = dto.summary; item.author = dto.author; item.note = dto.note
            item.aiSummary = dto.aiSummary; item.aiAnalyzedAt = dto.aiAnalyzedAt; item.categories = dto.categories
            item.imageName = adopt(dto.imageName)
            item.isFilmed = dto.isFilmed; item.filmedAt = dto.filmedAt
            item.attachmentName = adopt(dto.attachmentName); item.attachmentIsVideo = dto.attachmentIsVideo
            item.isUnavailable = dto.isUnavailable; item.metadataFetchedAt = dto.metadataFetchedAt
            item.originalURLString = dto.originalURLString; item.hashtags = dto.hashtags; item.musicTitle = dto.musicTitle
            item.durationSeconds = dto.durationSeconds; item.placeName = dto.placeName; item.editedFieldsRaw = dto.editedFields
            item.dismissedCollectionIDs = dto.dismissedCollectionIDs
            context.insert(item)
            item.collections = dto.collectionIDs.compactMap { collectionByID[$0] }
            summary.trends += 1
        }

        for dto in manifest.wishes {
            if library.wish(id: dto.id) != nil || library.wish(key: dto.canonicalKey) != nil { summary.skipped += 1; continue }
            let item = WishItem(id: dto.id, title: dto.title, ownerRaw: dto.owner, urlString: dto.urlString, canonicalKey: dto.canonicalKey, createdAt: dto.createdAt)
            item.priceText = dto.priceText; item.details = dto.details; item.note = dto.note
            item.priority = dto.priority; item.statusRaw = dto.status
            item.imageName = adopt(dto.imageName); item.metadataFetchedAt = dto.metadataFetchedAt
            item.originalURLString = dto.originalURLString; item.fullTitle = dto.fullTitle; item.brand = dto.brand
            item.storeName = dto.storeName; item.colorText = dto.colorText; item.sizeText = dto.sizeText
            item.availabilityRaw = dto.availability; item.regularPriceText = dto.regularPriceText
            item.priceUpdatedAt = dto.priceUpdatedAt; item.extraImageURLs = dto.extraImageURLs; item.editedFieldsRaw = dto.editedFields
            context.insert(item)
            summary.wishes += 1
        }

        for dto in manifest.ideas {
            if library.idea(id: dto.id) != nil || library.idea(key: dto.canonicalKey) != nil { summary.skipped += 1; continue }
            let item = Idea(id: dto.id, title: dto.title, urlString: dto.urlString, canonicalKey: dto.canonicalKey, createdAt: dto.createdAt)
            item.details = dto.details; item.isDone = dto.isDone; item.doneAt = dto.doneAt
            item.imageName = adopt(dto.imageName); item.metadataFetchedAt = dto.metadataFetchedAt
            item.originalURLString = dto.originalURLString; item.editedFieldsRaw = dto.editedFields
            item.dismissedCollectionIDs = dto.dismissedCollectionIDs
            context.insert(item)
            item.collections = dto.collectionIDs.compactMap { collectionByID[$0] }
            summary.ideas += 1
        }

        try context.save()
        if Prefs.partnerName.isEmpty, let name = manifest.partnerName, !name.isEmpty { Prefs.partnerName = name }
        return summary
    }
}
