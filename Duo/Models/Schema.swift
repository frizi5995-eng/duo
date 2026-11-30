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

/// 1.2.0: V1 plus extracted details (product, video), a theme per collection, and markers for manual edits.
/// Every new property is optional, so rows written by 1.0/1.1 stay valid as they are (nil = "not known yet").
enum DuoSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    static var models: [any PersistentModel.Type] { [Trend.self, WishItem.self, Idea.self, ItemCollection.self] }

    @Model
    final class ItemCollection {
        @Attribute(.unique) var id: String
        var name: String
        var createdAt: Date
        @Relationship(inverse: \Trend.collections) var trends: [Trend] = []
        @Relationship(inverse: \Idea.collections) var ideas: [Idea] = []
        // 1.2
        /// `CollectionTheme` raw value chosen by the user; nil or "auto" = derived from name and content.
        var themeRaw: String?

        init(id: String = UUID().uuidString, name: String, createdAt: Date = .now) {
            self.id = id; self.name = name; self.createdAt = createdAt
        }
    }

    @Model
    final class Trend {
        @Attribute(.unique) var id: String
        var urlString: String
        var canonicalKey: String
        var platformRaw: String
        var title: String
        var summary: String
        var author: String
        var note: String
        var aiSummary: String
        var aiAnalyzedAt: Date?
        var categories: [String]
        var imageName: String?
        var isFilmed: Bool
        var filmedAt: Date?
        var attachmentName: String?
        var attachmentIsVideo: Bool
        var isUnavailable: Bool
        var metadataFetchedAt: Date?
        var createdAt: Date
        var collections: [ItemCollection] = []
        // 1.2
        /// The link exactly as it was shared (short link, tracking parameters and all). `urlString` is the clean one.
        var originalURLString: String?
        var hashtags: [String]?
        /// "Song — Artist" when the platform names real music.
        var musicTitle: String?
        var durationSeconds: Int?
        /// Place the post is tagged with.
        var placeName: String?
        /// Fields the user changed by hand ("title summary image categories"); a refresh never overwrites them.
        var editedFieldsRaw: String?
        /// Collections the user took this item out of (or declined): never added automatically again.
        var dismissedCollectionIDs: [String]?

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
        /// Short card title ("JPG Le Beau").
        var title: String
        var ownerRaw: String
        /// Current price as shown ("73,01 £", "24,50–31 $").
        var priceText: String
        var urlString: String
        var canonicalKey: String
        var details: String
        var note: String
        var priority: Int
        var statusRaw: String
        var imageName: String?
        var metadataFetchedAt: Date?
        var createdAt: Date
        // 1.2
        var originalURLString: String?
        /// The shop's full product name.
        var fullTitle: String?
        var brand: String?
        var storeName: String?
        var colorText: String?
        var sizeText: String?
        /// `DuoCore.Availability` raw value.
        var availabilityRaw: String?
        /// Price before the discount, only when the shop states one.
        var regularPriceText: String?
        /// When `priceText` was read from the shop.
        var priceUpdatedAt: Date?
        /// More pictures of the product (remote addresses; shown on the detail screen only).
        var extraImageURLs: [String]?
        var editedFieldsRaw: String?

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
        // 1.2
        var originalURLString: String?
        var editedFieldsRaw: String?
        var dismissedCollectionIDs: [String]?

        init(id: String = UUID().uuidString, title: String, urlString: String = "", canonicalKey: String = "", createdAt: Date = .now) {
            self.id = id; self.title = title; self.details = ""; self.urlString = urlString; self.canonicalKey = canonicalKey
            self.imageName = nil; self.isDone = false; self.doneAt = nil; self.metadataFetchedAt = nil; self.createdAt = createdAt
        }
    }
}

typealias Trend = DuoSchemaV2.Trend
typealias WishItem = DuoSchemaV2.WishItem
typealias Idea = DuoSchemaV2.Idea
typealias ItemCollection = DuoSchemaV2.ItemCollection
typealias CurrentSchema = DuoSchemaV2

/// How the database changes between app versions — read before touching any @Model above:
///
/// 1. `DuoSchemaV1` (1.0.0, 1.1.0) and `DuoSchemaV2` (1.2.0) are frozen once released. Never rename, retype or
///    delete their properties. `DataSafetyTests` fingerprints both and fails the build on an accidental change.
/// 2. A change goes into a new `DuoSchemaV3` (a copy of the latest with the change), appended to `schemas`, plus a
///    `MigrationStage`. New properties are optional (or have defaults) so existing rows stay valid.
/// 3. The upgrade test in CI installs the previous release, fills it with data, installs the new build over it
///    and checks that everything is still there.
/// 4. Before a new build opens the store, `StoreGuard` copies it; if opening fails, nothing is deleted.
enum DuoMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [DuoSchemaV1.self, DuoSchemaV2.self] }
    /// V1 → V2 only adds optional properties: a lightweight migration, done by SwiftData in place.
    static var stages: [MigrationStage] { [.lightweight(fromVersion: DuoSchemaV1.self, toVersion: DuoSchemaV2.self)] }
}

/// Which fields the user has edited by hand. Stored as space-separated names so new fields need no migration.
struct EditedFields: OptionSet {
    let rawValue: Int
    static let title = EditedFields(rawValue: 1 << 0)
    static let summary = EditedFields(rawValue: 1 << 1)
    static let image = EditedFields(rawValue: 1 << 2)
    static let price = EditedFields(rawValue: 1 << 3)
    static let categories = EditedFields(rawValue: 1 << 4)
    static let author = EditedFields(rawValue: 1 << 5)

    private static let names: [(EditedFields, String)] = [(.title, "title"), (.summary, "summary"), (.image, "image"),
                                                          (.price, "price"), (.categories, "categories"), (.author, "author")]

    init(rawValue: Int) { self.rawValue = rawValue }

    init(stored: String?) {
        let words = Set((stored ?? "").split(separator: " ").map(String.init))
        var v: EditedFields = []
        for (f, n) in Self.names where words.contains(n) { v.insert(f) }
        self = v
    }

    var stored: String? {
        let s = Self.names.filter { contains($0.0) }.map { $0.1 }.joined(separator: " ")
        return s.isEmpty ? nil : s
    }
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

extension WishOwner {
    /// Atmosphere of each Wishlist tab.
    var theme: CollectionTheme {
        switch self {
        case .partner: return .romance
        case .mine: return .classic
        case .ours: return .together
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

    /// Text shown under "Суть": the meaningful part of the author's caption, without hashtag walls and links.
    /// The caption itself stays untouched in `summary`.
    var essence: String {
        let condensed = TextTools.condense(summary)
        return condensed.isEmpty ? summary : condensed
    }
    var tags: [String] { hashtags ?? [] }
    var searchFields: [String] {
        [title, summary, author, note, musicTitle ?? "", placeName ?? ""] + tags + collections.map { $0.name } + trendCategories.map { $0.title }
    }
    var classifierInput: Classifier.Input {
        Classifier.Input(title: title, text: summary, hashtags: tags, place: placeName)
    }
    var edited: EditedFields { EditedFields(stored: editedFieldsRaw) }
    func markEdited(_ fields: EditedFields) { editedFieldsRaw = edited.union(fields).stored }
}

extension WishItem {
    var owner: WishOwner { WishOwner(rawValue: ownerRaw) ?? .ours }
    var status: WishStatus { WishStatus(rawValue: statusRaw) ?? .wanted }
    var url: URL? { urlString.isEmpty ? nil : URL(string: urlString) }
    var availability: Availability { availabilityRaw.flatMap(Availability.init(rawValue:)) ?? .unknown }
    var extraImages: [URL] { (extraImageURLs ?? []).compactMap(URL.init(string:)) }
    /// Size and colour from the shop, joined for one line on the detail screen.
    var variantText: String? {
        let parts = [sizeText, colorText].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    var searchFields: [String] { [title, priceText, details, note, fullTitle ?? "", brand ?? "", storeName ?? ""] }
    var edited: EditedFields { EditedFields(stored: editedFieldsRaw) }
    func markEdited(_ fields: EditedFields) { editedFieldsRaw = edited.union(fields).stored }
}

extension Idea {
    var url: URL? { urlString.isEmpty ? nil : URL(string: urlString) }
    var searchFields: [String] { [title, details] + collections.map { $0.name } }
    var classifierInput: Classifier.Input {
        Classifier.Input(title: title, text: details, hashtags: TextTools.hashtags(in: details))
    }
    var edited: EditedFields { EditedFields(stored: editedFieldsRaw) }
    func markEdited(_ fields: EditedFields) { editedFieldsRaw = edited.union(fields).stored }
}

extension ItemCollection {
    /// The user's explicit theme, or `.auto`.
    var chosenTheme: CollectionTheme { themeRaw.flatMap(CollectionTheme.init(rawValue:)) ?? .auto }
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
