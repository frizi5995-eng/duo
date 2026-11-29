import Foundation
import SwiftData
import DuoCore

struct SaveResult {
    let section: AppSection
    let itemID: String
    /// True when the link was already in this section: nothing new was created.
    let isDuplicate: Bool
}

/// Every write to the library goes through here: saving links, duplicate protection, metadata, media cleanup.
@MainActor
final class Library {
    let container: ModelContainer
    let media: MediaStore
    let http: URLSessionHTTP
    let pipeline: MetadataPipeline
    var onNotice: ((String) -> Void)?
    /// Ids whose metadata is being fetched right now (prevents double work when the app becomes active twice).
    private var inFlight = Set<String>()

    var context: ModelContext { container.mainContext }

    init(container: ModelContainer, media: MediaStore, http: URLSessionHTTP) {
        self.container = container
        self.media = media
        self.http = http
        let language = Locale.preferredLanguages.prefix(2).joined(separator: ",") + ",en;q=0.8"
        self.pipeline = MetadataPipeline(http: http, acceptLanguage: language)
    }

    func save() {
        do { try context.save() } catch { print("Duo: save failed: \(error)") }
    }

    // MARK: Lookups

    func trend(id: String) -> Trend? {
        (try? context.fetch(FetchDescriptor<Trend>(predicate: #Predicate { $0.id == id })))?.first
    }

    func wish(id: String) -> WishItem? {
        (try? context.fetch(FetchDescriptor<WishItem>(predicate: #Predicate { $0.id == id })))?.first
    }

    func idea(id: String) -> Idea? {
        (try? context.fetch(FetchDescriptor<Idea>(predicate: #Predicate { $0.id == id })))?.first
    }

    func trend(key: String) -> Trend? {
        guard !key.isEmpty else { return nil }
        return (try? context.fetch(FetchDescriptor<Trend>(predicate: #Predicate { $0.canonicalKey == key })))?.first
    }

    func wish(key: String) -> WishItem? {
        guard !key.isEmpty else { return nil }
        return (try? context.fetch(FetchDescriptor<WishItem>(predicate: #Predicate { $0.canonicalKey == key })))?.first
    }

    func idea(key: String) -> Idea? {
        guard !key.isEmpty else { return nil }
        return (try? context.fetch(FetchDescriptor<Idea>(predicate: #Predicate { $0.canonicalKey == key })))?.first
    }

    func allCollections() -> [ItemCollection] {
        (try? context.fetch(FetchDescriptor<ItemCollection>(sortBy: [SortDescriptor(\.name)]))) ?? []
    }

    // MARK: Saving links

    /// Saves a link at once (the user sees it immediately) and fetches its preview in the background.
    @discardableResult
    func saveLink(_ url: URL, to section: AppSection, owner: WishOwner = Prefs.lastWishOwner, fetch: Bool = true) -> SaveResult {
        let link = LinkClassifier.classify(url)
        switch section {
        case .trends:
            if let existing = trend(key: link.canonicalKey) { return SaveResult(section: .trends, itemID: existing.id, isDuplicate: true) }
            let item = Trend(urlString: link.url.absoluteString, canonicalKey: link.canonicalKey, platformRaw: link.platform.rawValue)
            context.insert(item); save()
            if fetch { Task { await refreshTrend(id: item.id) } }
            return SaveResult(section: .trends, itemID: item.id, isDuplicate: false)
        case .wishlist:
            if let existing = wish(key: link.canonicalKey) { return SaveResult(section: .wishlist, itemID: existing.id, isDuplicate: true) }
            let item = WishItem(title: "", ownerRaw: owner.rawValue, urlString: link.url.absoluteString, canonicalKey: link.canonicalKey)
            context.insert(item); save()
            if fetch { Task { await refreshWish(id: item.id) } }
            return SaveResult(section: .wishlist, itemID: item.id, isDuplicate: false)
        case .ideas:
            if let existing = idea(key: link.canonicalKey) { return SaveResult(section: .ideas, itemID: existing.id, isDuplicate: true) }
            let item = Idea(title: "", urlString: link.url.absoluteString, canonicalKey: link.canonicalKey)
            context.insert(item); save()
            if fetch { Task { await refreshIdea(id: item.id) } }
            return SaveResult(section: .ideas, itemID: item.id, isDuplicate: false)
        }
    }

    @discardableResult
    func addWish(title: String, owner: WishOwner) -> WishItem {
        let item = WishItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines), ownerRaw: owner.rawValue)
        item.metadataFetchedAt = .now
        context.insert(item); save()
        return item
    }

    @discardableResult
    func addIdea(title: String) -> Idea {
        let item = Idea(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        item.metadataFetchedAt = .now
        context.insert(item); save()
        return item
    }

    // MARK: Metadata

    /// Fetches title, description, author and cover for a trend. Fills only empty fields: what the user typed stays.
    func refreshTrend(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = trend(id: id), let url = start.url else { return }
        if !force && start.metadataFetchedAt != nil { return }
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        let resolution = await pipeline.resolve(url)
        guard resolution.reachedNetwork, let item = trend(id: id) else { return }   // offline: stays pending

        if resolution.link.canonicalKey != item.canonicalKey {
            // A short link turned out to be a post that is already saved under its full address.
            if let other = trend(key: resolution.link.canonicalKey), other.id != item.id {
                delete(item)
                onNotice?(String(localized: "Этот тренд уже сохранён"))
                return
            }
            item.canonicalKey = resolution.link.canonicalKey
            item.urlString = resolution.link.url.absoluteString
            item.platformRaw = resolution.link.platform.rawValue
        }
        let md = resolution.metadata
        if item.title.isEmpty, let v = md.title { item.title = v }
        if item.summary.isEmpty, let v = md.summary { item.summary = v }
        if item.author.isEmpty, let v = md.author { item.author = v }
        item.isUnavailable = md.isUnavailable
        if item.categories.isEmpty {
            item.categories = CategorySuggester.suggest(title: item.title, summary: item.summary).map { $0.rawValue }
        }
        item.metadataFetchedAt = .now
        save()

        if item.imageName == nil, let name = await storeImage(from: resolution.imageCandidates) {
            if let current = trend(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
        if Prefs.aiAutomatic { _ = await TrendAnalyzer.analyze(trendID: id, in: self) }
    }

    func refreshWish(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = wish(id: id), let url = start.url else { return }
        if !force && start.metadataFetchedAt != nil { return }
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        let resolution = await pipeline.resolve(url)
        guard resolution.reachedNetwork, let item = wish(id: id) else { return }
        let md = resolution.metadata
        if item.title.isEmpty, let v = md.title { item.title = v }
        if item.priceText.isEmpty, let v = md.priceText { item.priceText = v }
        item.metadataFetchedAt = .now
        save()
        if item.imageName == nil, let name = await storeImage(from: resolution.imageCandidates) {
            if let current = wish(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
    }

    func refreshIdea(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = idea(id: id), let url = start.url else { return }
        if !force && start.metadataFetchedAt != nil { return }
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        let resolution = await pipeline.resolve(url)
        guard resolution.reachedNetwork, let item = idea(id: id) else { return }
        let md = resolution.metadata
        if item.title.isEmpty, let v = md.title { item.title = v }
        if item.details.isEmpty, let v = md.summary { item.details = v }
        item.metadataFetchedAt = .now
        save()
        if item.imageName == nil, let name = await storeImage(from: resolution.imageCandidates) {
            if let current = idea(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
    }

    /// Retries everything that was saved without a connection. Called when the app becomes active.
    func refreshPending() async {
        let trends = (try? context.fetch(FetchDescriptor<Trend>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let wishes = (try? context.fetch(FetchDescriptor<WishItem>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let ideas = (try? context.fetch(FetchDescriptor<Idea>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let trendIDs = trends.map { $0.id }
        let wishIDs = wishes.filter { !$0.urlString.isEmpty }.map { $0.id }
        let ideaIDs = ideas.filter { !$0.urlString.isEmpty }.map { $0.id }
        for id in trendIDs.prefix(20) { await refreshTrend(id: id) }
        for id in wishIDs.prefix(20) { await refreshWish(id: id) }
        for id in ideaIDs.prefix(20) { await refreshIdea(id: id) }
    }

    private func storeImage(from candidates: [URL]) async -> String? {
        guard !candidates.isEmpty, let data = await http.downloadImage(candidates) else { return nil }
        let media = self.media
        return await Task.detached(priority: .utility) { media.saveImage(data) }.value
    }

    /// Stores a picture chosen by the user. Runs the decoding off the main thread.
    func importImage(_ data: Data) async -> String? {
        let media = self.media
        return await Task.detached(priority: .userInitiated) { media.saveImage(data) }.value
    }

    // MARK: Deleting

    func delete(_ item: Trend) {
        media.delete(item.imageName)
        media.delete(item.attachmentName)
        context.delete(item); save()
    }

    func delete(_ item: WishItem) {
        media.delete(item.imageName)
        context.delete(item); save()
    }

    func delete(_ item: Idea) {
        media.delete(item.imageName)
        context.delete(item); save()
    }

    func delete(_ collection: ItemCollection) {
        context.delete(collection); save()
    }

    // MARK: Collections

    /// Finds a collection by name (case-insensitive) or creates it. Empty names are refused.
    @discardableResult
    func collection(named raw: String) -> ItemCollection? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let existing = allCollections().first(where: { $0.name.compare(name, options: [.caseInsensitive]) == .orderedSame }) {
            return existing
        }
        let created = ItemCollection(name: name)
        context.insert(created); save()
        return created
    }

    /// Renames a collection unless another one already has that name.
    @discardableResult
    func rename(_ collection: ItemCollection, to raw: String) -> Bool {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        if allCollections().contains(where: { $0.id != collection.id && $0.name.compare(name, options: [.caseInsensitive]) == .orderedSame }) {
            return false
        }
        collection.name = name; save()
        return true
    }

    func toggle(_ collection: ItemCollection, for trend: Trend) {
        if let i = trend.collections.firstIndex(where: { $0.id == collection.id }) { trend.collections.remove(at: i) }
        else { trend.collections.append(collection) }
        save()
    }

    func toggle(_ collection: ItemCollection, for idea: Idea) {
        if let i = idea.collections.firstIndex(where: { $0.id == collection.id }) { idea.collections.remove(at: i) }
        else { idea.collections.append(collection) }
        save()
    }
}
