// SwiftData schema (versioned). Pictures and videos live as files (see MediaStore); models keep file names only,
// so lists stay light and a backup is a plain copy of records + files.
import Foundation
import SwiftData
import DuoCore

enum DuoSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Trend.self, WishItem.self, Idea.self, ItemCollection.self] }

    /// A user-made group ("Италия 2026", "Зима") that can hold both trends and ideas.
    @Model
    final class ItemCollection {
        @Attribute(.unique) var id: String
        var name: String
        var createdAt: Date
        @Relationship(inverse: \Trend.collections) var trends: [Trend] = []
        @Relationship(inverse: \Idea.collections) var ideas: [Idea] = []

        init(id: String = UUID().uuidString, name: String, createdAt: Date = .now) {
            self.id = id; self.name = name; self.createdAt = createdAt
        }
    }

    @Model
    final class Trend {
        @Attribute(.unique) var id: String
        var urlString: String
        /// Stable key for duplicate protection (DuoCore.LinkClassifier).
        var canonicalKey: String
        var platformRaw: String
        var title: String
        /// Caption / description as published. Editable.
        var summary: String
        var author: String
        var note: String
        /// Legacy field from 1.0.0 (optional AI explanation, removed in 1.1.0). Kept so that schema V1 stays
        /// byte-for-byte compatible with stores written by 1.0.0. Never written any more.
        var aiSummary: String
        var aiAnalyzedAt: Date?
        var categories: [String]
        var imageName: String?
        var isFilmed: Bool
        var filmedAt: Date?
        /// The couple's own photo or video of the filmed trend.
        var attachmentName: String?
        var attachmentIsVideo: Bool
        var isUnavailable: Bool
        /// nil = metadata still has to be fetched (saved offline, or the fetch has not finished).
        var metadataFetchedAt: Date?
        var createdAt: Date
        var collections: [ItemCollection] = []

        init(id: String = UUID().uuidString, urlString: String, canonicalKey: String, platformRaw: String, createdAt: Date = .now) {
            self.id = id; self.urlString = urlString; self.canonicalKey = canonicalKey; self.platformRaw = platformRaw
            self.title = ""; self.summary = ""; self.author = ""; self.note = ""; self.aiSummary = ""
            self.aiAnalyzedAt = nil; self.categories = []; self.imageName = nil
            self.isFilmed = false; self.filmedAt = nil; self.attachmentName = nil; self.attachmentIsVideo = false
            self.isUnavailable = false; self.metadataFetchedAt = nil; self.createdAt = createdAt
        }
    }

    @Model
    final class WishItem {
        @Attribute(.unique) var id: String
        var title: String
        var ownerRaw: String
        var priceText: String
        var urlString: String
        var canonicalKey: String
        /// Size, colour and similar.
        var details: String
        var note: String
        var priority: Int
        var statusRaw: String
        var imageName: String?
        var metadataFetchedAt: Date?
        var createdAt: Date

        init(id: String = UUID().uuidString, title: String, ownerRaw: String, urlString: String = "", canonicalKey: String = "", createdAt: Date = .now) {
            self.id = id; self.title = title; self.ownerRaw = ownerRaw; self.priceText = ""
            self.urlString = urlString; self.canonicalKey = canonicalKey; self.details = ""; self.note = ""
            self.priority = 0; self.statusRaw = WishStatus.wanted.rawValue; self.imageName = nil
            self.metadataFetchedAt = nil; self.createdAt = createdAt
        }
    }

    @Model
    final class Idea {
        @Attribute(.unique) var id: String
        var title: String
        var details: String
        var urlString: String
        var canonicalKey: String
        var imageName: String?
        var isDone: Bool
        var doneAt: Date?
        var metadataFetchedAt: Date?
        var createdAt: Date
        var collections: [ItemCollection] = []

        init(id: String = UUID().uuidString, title: String, urlString: String = "", canonicalKey: String = "", createdAt: Date = .now) {
            self.id = id; self.title = title; self.details = ""; self.urlString = urlString; self.canonicalKey = canonicalKey
            self.imageName = nil; self.isDone = false; self.doneAt = nil; self.metadataFetchedAt = nil; self.createdAt = createdAt
        }
    }
}

typealias Trend = DuoSchemaV1.Trend
typealias WishItem = DuoSchemaV1.WishItem
typealias Idea = DuoSchemaV1.Idea
typealias ItemCollection = DuoSchemaV1.ItemCollection

/// How the database changes between app versions — read before touching any @Model above:
///
/// 1. `DuoSchemaV1` is frozen: it is what 1.0.0 and 1.1.0 write. Never rename, retype or delete its properties.
///    `DataSafetyTests.testSchemaV1IsUnchanged` fails the build if it changes by accident.
/// 2. A change goes into a new `DuoSchemaV2` (a copy of V1 with the change), appended to `schemas`, plus a
///    `MigrationStage` from V1 to V2 below. New properties need default values so existing rows stay valid.
/// 3. The upgrade test in CI installs the previous release, fills it with data, installs the new build over it
///    and checks that everything is still there.
/// 4. Before a new build opens the store, `StoreGuard` copies it; if opening fails, nothing is deleted.
enum DuoMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [DuoSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

// MARK: - Small enums stored as raw strings

enum WishOwner: String, CaseIterable, Identifiable {
    case partner, mine, ours
    var id: String { rawValue }

    var title: String {
        switch self {
        case .partner:
            let name = Prefs.partnerName
            return name.isEmpty ? String(localized: "Её") : name
        case .mine: return String(localized: "Мои")
        case .ours: return String(localized: "Наши")
        }
    }

    /// Heading used when a list is exported for someone else.
    var exportHeading: String {
        switch self {
        case .partner:
            let name = Prefs.partnerName
            return name.isEmpty ? String(localized: "Её wishlist") : String(localized: "Wishlist: \(name)")
        case .mine: return String(localized: "Мой wishlist")
        case .ours: return String(localized: "Наш wishlist")
        }
    }
}

enum WishStatus: String, CaseIterable, Identifiable {
    case wanted, bought, gifted
    var id: String { rawValue }

    var title: String {
        switch self {
        case .wanted: return String(localized: "Хочет")
        case .bought: return String(localized: "Куплено")
        case .gifted: return String(localized: "Подарено")
        }
    }

    var symbol: String {
        switch self {
        case .wanted: return "heart"
        case .bought: return "bag"
        case .gifted: return "gift"
        }
    }
}

extension Trend {
    var platform: LinkPlatform { LinkPlatform(rawValue: platformRaw) ?? .web }
    var url: URL? { URL(string: urlString) }
    var trendCategories: [TrendCategory] { categories.compactMap { TrendCategory(rawValue: $0) } }

    /// Title for cards. Nothing is invented: without a real title the card shows where the link leads.
    var displayTitle: String {
        if !title.isEmpty { return title }
        if !author.isEmpty { return author }
        return platform.displayName
    }

    /// Text shown under "Суть": the author's own caption or description (editable).
    var essence: String { summary }
    var searchFields: [String] { [title, summary, author, note] + collections.map { $0.name } + trendCategories.map { $0.title } }
}

extension WishItem {
    var owner: WishOwner { WishOwner(rawValue: ownerRaw) ?? .ours }
    var status: WishStatus { WishStatus(rawValue: statusRaw) ?? .wanted }
    var url: URL? { urlString.isEmpty ? nil : URL(string: urlString) }
    var searchFields: [String] { [title, priceText, details, note] }
}

extension Idea {
    var url: URL? { urlString.isEmpty ? nil : URL(string: urlString) }
    var searchFields: [String] { [title, details] + collections.map { $0.name } }
}

extension LinkPlatform {
    var displayName: String {
        switch self {
        case .tiktok: return "TikTok"
        case .instagram: return "Instagram"
        case .pinterest: return "Pinterest"
        case .youtube: return "YouTube"
        case .web: return String(localized: "Ссылка")
        }
    }

    var symbol: String {
        switch self {
        case .tiktok: return "music.note"
        case .instagram: return "camera"
        case .pinterest: return "pin"
        case .youtube: return "play.rectangle"
        case .web: return "link"
        }
    }
}

extension TrendCategory {
    var title: String {
        switch self {
        case .couple: return String(localized: "Пара")
        case .travel: return String(localized: "Путешествия")
        case .funny: return String(localized: "Смешное")
        case .dance: return String(localized: "Танец")
        case .food: return String(localized: "Еда")
        case .style: return String(localized: "Стиль")
        case .beauty: return String(localized: "Красота")
        case .home: return String(localized: "Дом")
        case .fitness: return String(localized: "Спорт")
        case .pets: return String(localized: "Питомцы")
        case .photo: return String(localized: "Фотоидея")
        case .transition: return String(localized: "Монтаж")
        case .challenge: return String(localized: "Челлендж")
        case .diy: return String(localized: "Своими руками")
        }
    }
}
