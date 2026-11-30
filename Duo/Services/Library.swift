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
///
/// Rules that protect the user's data:
/// - a link is written to the store before anything is fetched, so it is never lost when a site is down;
/// - a refresh fills only empty fields; fields the user edited (`editedFieldsRaw`) are never overwritten;
/// - items are added to existing collections only on strong evidence, never to collections the user took them out of,
///   and collections are never created automatically.
@MainActor
final class Library {
    let container: ModelContainer
    let media: MediaStore
    let http: URLSessionHTTP
    let pipeline: MetadataPipeline
    var onNotice: ((String) -> Void)?
    /// Link Presentation fallback (on in the app, off in unit tests that must not touch the network).
    var usesSystemPreviews = true

    /// Ids whose metadata is being fetched right now (prevents double work when the app becomes active twice).
    private var inFlight = Set<String>()
    /// At most two links are fetched at once; the rest wait their turn.
    private let maxConcurrent = 2
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Same link asked twice (a trend and an idea, a quick double tap): one network resolution.
    private var resolving: [String: Task<MetadataResolution, Never>] = [:]
    /// Recently resolved links, so a re-save or a second section does not fetch again.
    private var cache: [String: (MetadataResolution, Date)] = [:]
    private let cacheLifetime: TimeInterval = 30 * 60
    /// Failed attempts in this launch; an item that keeps failing waits for the next launch.
    private var attempts: [String: Int] = [:]
    private let maxAttemptsPerLaunch = 3

    var context: ModelContext { container.mainContext }

    init(container: ModelContainer, media: MediaStore, http: URLSessionHTTP) {
        self.container = container
        self.media = media
        self.http = http
        let preferred = Locale.preferredLanguages
        let language = preferred.prefix(2).joined(separator: ",") + ",en;q=0.8"
        let shortTitles: TitleShortener.Language = (preferred.first ?? "ru").hasPrefix("ru") ? .ru : .en
        self.pipeline = MetadataPipeline(http: http, acceptLanguage: language, language: shortTitles)
    }

    @discardableResult
    func save() -> Bool {
        do { try context.save(); return true } catch { print("Duo: save failed: \(error)"); return false }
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
    /// `original` is the link exactly as shared; the stored `urlString` is the cleaned one.
    @discardableResult
    func saveLink(_ url: URL, to section: AppSection, owner: WishOwner = Prefs.lastWishOwner, fetch: Bool = true) -> SaveResult {
        let link = LinkClassifier.classify(url)
        let original = url.absoluteString
        switch section {
        case .trends:
            if let existing = trend(key: link.canonicalKey) { return SaveResult(section: .trends, itemID: existing.id, isDuplicate: true) }
            let item = Trend(urlString: link.url.absoluteString, canonicalKey: link.canonicalKey, platformRaw: link.platform.rawValue)
            if original != item.urlString { item.originalURLString = original }
            context.insert(item); save()
            if fetch { Task { await refreshTrend(id: item.id) } }
            return SaveResult(section: .trends, itemID: item.id, isDuplicate: false)
        case .wishlist:
            if let existing = wish(key: link.canonicalKey) { return SaveResult(section: .wishlist, itemID: existing.id, isDuplicate: true) }
            let item = WishItem(title: "", ownerRaw: owner.rawValue, urlString: link.url.absoluteString, canonicalKey: link.canonicalKey)
            if original != item.urlString { item.originalURLString = original }
            context.insert(item); save()
            if fetch { Task { await refreshWish(id: item.id) } }
            return SaveResult(section: .wishlist, itemID: item.id, isDuplicate: false)
        case .ideas:
            if let existing = idea(key: link.canonicalKey) { return SaveResult(section: .ideas, itemID: existing.id, isDuplicate: true) }
            let item = Idea(title: "", urlString: link.url.absoluteString, canonicalKey: link.canonicalKey)
            if original != item.urlString { item.originalURLString = original }
            context.insert(item); save()
            if fetch { Task { await refreshIdea(id: item.id) } }
            return SaveResult(section: .ideas, itemID: item.id, isDuplicate: false)
        }
    }

    @discardableResult
    func addWish(title: String, owner: WishOwner) -> WishItem {
        let item = WishItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines), ownerRaw: owner.rawValue)
        item.metadataFetchedAt = .now
        item.editedFieldsRaw = EditedFields.title.stored
        context.insert(item); save()
        return item
    }

    @discardableResult
    func addIdea(title: String) -> Idea {
        let item = Idea(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        item.metadataFetchedAt = .now
        item.editedFieldsRaw = EditedFields.title.stored
        context.insert(item); save()
        autoCollect(idea: item)
        return item
    }

    // MARK: Fetching (limited, coalesced, cached)

    private func acquireSlot() async {
        if running < maxConcurrent { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func releaseSlot() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() }
    }

    /// One resolution per link at a time; recent answers are reused unless `fresh` is asked for.
    private func resolve(_ url: URL, fresh: Bool) async -> MetadataResolution {
        let key = LinkClassifier.classify(url).canonicalKey
        if !fresh, let hit = cache[key], Date().timeIntervalSince(hit.1) < cacheLifetime { return hit.0 }
        if let pending = resolving[key] { return await pending.value }
        let pipeline = self.pipeline
        let task = Task<MetadataResolution, Never> { [weak self] in
            await self?.acquireSlot()
            let r = await pipeline.resolve(url)
            await self?.releaseSlot()
            return r
        }
        resolving[key] = task
        let r = await task.value
        resolving[key] = nil
        if r.reachedNetwork { cache[key] = (r, Date()); cache[r.link.canonicalKey] = (r, Date()) }
        if cache.count > 200 { cache = cache.filter { Date().timeIntervalSince($0.value.1) < cacheLifetime } }
        return r
    }

    struct SystemPreview { var tried = false; var image: Data? }

    /// Fills the title (and fetches a picture) through Link Presentation when the page itself did not provide them.
    private func systemPreviewIfNeeded(_ r: inout MetadataResolution, needTitle: Bool, needImage: Bool) async -> SystemPreview {
        guard usesSystemPreviews, r.reachedNetwork, !r.metadata.isUnavailable, needTitle || needImage else { return SystemPreview() }
        guard let preview = await LinkPreviewFallback.fetch(r.link.url) else { return SystemPreview(tried: true) }
        if needTitle, r.metadata.title == nil, let t = preview.title {
            r.metadata.title = TextTools.shortCaptionTitle(t, limit: 90)
            r.metadata.fullTitle = r.metadata.fullTitle ?? t
            r.metadata.sources.append("linkpresentation")
        }
        return SystemPreview(tried: true, image: preview.image)
    }

    /// The cover: the best candidate from the page, else the system preview's picture (fetched now if needed).
    private func storeCover(_ r: MetadataResolution, preview: SystemPreview) async -> String? {
        if let name = await storeImage(from: r.imageCandidates, fallback: preview.image) { return name }
        guard !preview.tried, usesSystemPreviews, r.reachedNetwork, !r.metadata.isUnavailable,
              let data = await LinkPreviewFallback.fetch(r.link.url)?.image else { return nil }
        let media = self.media
        return await Task.detached(priority: .utility) { media.saveImage(data) }.value
    }

    private func shouldTry(_ id: String, force: Bool) -> Bool {
        if force { attempts[id] = 0; return true }
        return (attempts[id] ?? 0) < maxAttemptsPerLaunch
    }

    private func noteFailure(_ id: String) { attempts[id, default: 0] += 1 }

    // MARK: Trends

    /// Fetches title, caption, author, cover and video details. Fills only empty fields; what the user edited stays.
    func refreshTrend(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = trend(id: id), let url = start.url, shouldTry(id, force: force) else { return }
        if !force && start.metadataFetchedAt != nil { return }
        let firstTime = start.metadataFetchedAt == nil
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        var resolution = await resolve(url, fresh: force)
        guard resolution.reachedNetwork, let item = trend(id: id) else { noteFailure(id); return }   // offline: stays pending

        if resolution.link.canonicalKey != item.canonicalKey {
            // A short link turned out to be a post that is already saved under its full address.
            if let other = trend(key: resolution.link.canonicalKey), other.id != item.id {
                delete(item)
                onNotice?(String(localized: "Этот тренд уже сохранён"))
                return
            }
            if item.originalURLString == nil { item.originalURLString = item.urlString }
            item.canonicalKey = resolution.link.canonicalKey
            item.urlString = resolution.link.url.absoluteString
            item.platformRaw = resolution.link.platform.rawValue
        }
        let preview = await systemPreviewIfNeeded(&resolution, needTitle: item.title.isEmpty && resolution.metadata.title == nil,
                                                  needImage: item.imageName == nil && resolution.imageCandidates.isEmpty)
        guard trend(id: id) != nil else { return }   // deleted while loading
        apply(resolution.metadata, to: item)
        item.metadataFetchedAt = .now
        save()
        if firstTime { autoCollect(trend: item) }

        if item.imageName == nil, let name = await storeCover(resolution, preview: preview) {
            if let current = trend(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
    }

    func apply(_ md: LinkMetadata, to item: Trend) {
        let edited = EditedFields(stored: item.editedFieldsRaw)
        if item.title.isEmpty, !edited.contains(.title), let v = md.title { item.title = v }
        if item.summary.isEmpty, !edited.contains(.summary), let v = md.summary { item.summary = v }
        if item.author.isEmpty, !edited.contains(.author), let v = md.author { item.author = v }
        item.isUnavailable = md.isUnavailable
        if item.hashtags == nil, !md.media.hashtags.isEmpty { item.hashtags = Array(md.media.hashtags.prefix(20)) }
        if item.musicTitle == nil { item.musicTitle = md.media.music }
        if item.durationSeconds == nil { item.durationSeconds = md.media.durationSeconds }
        if item.placeName == nil { item.placeName = md.media.place }
        if item.categories.isEmpty, !edited.contains(.categories) {
            item.categories = Classifier.categories(item.classifierInput, limit: 2).map { $0.rawValue }
        }
    }

    // MARK: Wishes

    func refreshWish(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = wish(id: id), let url = start.url, shouldTry(id, force: force) else { return }
        if !force && start.metadataFetchedAt != nil { return }
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        var resolution = await resolve(url, fresh: force)
        guard resolution.reachedNetwork, let item = wish(id: id) else { noteFailure(id); return }
        let preview = await systemPreviewIfNeeded(&resolution, needTitle: item.title.isEmpty && resolution.metadata.title == nil,
                                                  needImage: item.imageName == nil && resolution.imageCandidates.isEmpty)
        guard wish(id: id) != nil else { return }
        apply(resolution.metadata, to: item, updatePrice: force)
        item.metadataFetchedAt = .now
        save()
        if item.imageName == nil, let name = await storeCover(resolution, preview: preview) {
            if let current = wish(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
    }

    func apply(_ md: LinkMetadata, to item: WishItem, updatePrice: Bool) {
        let edited = EditedFields(stored: item.editedFieldsRaw)
        if !edited.contains(.title) {
            if item.title.isEmpty, let v = md.title { item.title = v }
            // A 1.1 item that still carries the shop's long name gets the short one; the long one is kept.
            else if let full = md.fullTitle, let short = md.title, item.title == full, short != full { item.title = short }
        }
        if item.fullTitle == nil, let full = md.fullTitle, full != item.title { item.fullTitle = full }
        if let p = md.product {
            if item.brand == nil { item.brand = p.brand }
            if item.colorText == nil { item.colorText = p.color }
            if item.sizeText == nil { item.sizeText = p.size }
        }
        if item.storeName == nil { item.storeName = md.siteName }
        let images = md.extraImages.map { $0.absoluteString }
        if item.extraImageURLs == nil, !images.isEmpty { item.extraImageURLs = Array(images.prefix(5)) }

        // Price: filled when empty; replaced only by an explicit price refresh, never after a manual edit.
        guard !edited.contains(.price), let price = md.price, price.isValid, let text = price.displayText else { return }
        if item.priceText.isEmpty || updatePrice {
            item.priceText = text
            item.regularPriceText = price.regularText
            item.priceUpdatedAt = .now
            if let a = md.product?.availability, a != .unknown { item.availabilityRaw = a.rawValue }
        }
    }

    enum PriceRefreshOutcome { case updated, unchanged, notFound, offline, editedByHand }

    /// "Обновить цену": asks the shop again, right now. No background monitoring.
    func refreshPrice(id: String) async -> PriceRefreshOutcome {
        guard let start = wish(id: id), let url = start.url else { return .notFound }
        if EditedFields(stored: start.editedFieldsRaw).contains(.price) { return .editedByHand }
        let before = start.priceText
        let resolution = await resolve(url, fresh: true)
        guard resolution.reachedNetwork else { return .offline }
        guard let item = wish(id: id) else { return .notFound }
        guard resolution.metadata.price?.isValid == true else { return .notFound }
        apply(resolution.metadata, to: item, updatePrice: true)
        save()
        return item.priceText == before ? .unchanged : .updated
    }

    // MARK: Ideas

    func refreshIdea(id: String, force: Bool = false) async {
        guard !inFlight.contains(id), let start = idea(id: id), let url = start.url, shouldTry(id, force: force) else { return }
        if !force && start.metadataFetchedAt != nil { return }
        let firstTime = start.metadataFetchedAt == nil
        inFlight.insert(id)
        defer { inFlight.remove(id) }

        var resolution = await resolve(url, fresh: force)
        guard resolution.reachedNetwork, let item = idea(id: id) else { noteFailure(id); return }
        let preview = await systemPreviewIfNeeded(&resolution, needTitle: item.title.isEmpty && resolution.metadata.title == nil,
                                                  needImage: item.imageName == nil && resolution.imageCandidates.isEmpty)
        guard idea(id: id) != nil else { return }
        let md = resolution.metadata
        let edited = EditedFields(stored: item.editedFieldsRaw)
        if item.title.isEmpty, !edited.contains(.title), let v = md.title { item.title = v }
        if item.details.isEmpty, !edited.contains(.summary), let v = md.summary { item.details = v }
        item.metadataFetchedAt = .now
        save()
        if firstTime { autoCollect(idea: item, extra: md.classifierInput) }
        if item.imageName == nil, let name = await storeCover(resolution, preview: preview) {
            if let current = idea(id: id), current.imageName == nil { current.imageName = name; save() } else { media.delete(name) }
        }
    }

    /// Links that arrived through the Share menu while Duo was closed (see `ShareInbox`). Each file is deleted only
    /// after its link is in the database; a link that is already saved counts as done. Returns the number of new items.
    @discardableResult
    func importShareInbox(folder: URL? = ShareInbox.folder()) -> Int {
        guard let folder else { return 0 }
        var added = 0
        for (file, item) in ShareInbox.pending(in: folder) {
            guard let link = LinkClassifier.firstURL(in: item.text) else { ShareInbox.remove(file); continue }
            let section = AppSection(SectionSuggester.suggest(for: LinkClassifier.classify(link)))
            let result = saveLink(link, to: section, fetch: false)
            guard save() else { continue }    // keep the file; the next activation tries again
            ShareInbox.remove(file)
            if !result.isDuplicate { added += 1 }
        }
        if added > 0 { onNotice?(String(localized: "Из меню «Поделиться»: \(added)")) }
        return added
    }

    /// Retries everything that was saved without a connection. Called when the app becomes active.
    func refreshPending() async {
        let trends = (try? context.fetch(FetchDescriptor<Trend>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let wishes = (try? context.fetch(FetchDescriptor<WishItem>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let ideas = (try? context.fetch(FetchDescriptor<Idea>(predicate: #Predicate { $0.metadataFetchedAt == nil }))) ?? []
        let trendIDs = trends.map { $0.id }
        let wishIDs = wishes.filter { !$0.urlString.isEmpty }.map { $0.id }
        let ideaIDs = ideas.filter { !$0.urlString.isEmpty }.map { $0.id }
        // Two at a time (the slot limit), newest first is not needed: everything pending is small.
        await withTaskGroup(of: Void.self) { group in
            for id in trendIDs.prefix(20) { group.addTask { await self.refreshTrend(id: id) } }
            for id in wishIDs.prefix(20) { group.addTask { await self.refreshWish(id: id) } }
            for id in ideaIDs.prefix(20) { group.addTask { await self.refreshIdea(id: id) } }
        }
    }

    private func storeImage(from candidates: [URL], fallback: Data? = nil) async -> String? {
        let media = self.media
        if !candidates.isEmpty, let data = await http.downloadImage(candidates),
           let name = await Task.detached(priority: .utility, operation: { media.saveImage(data) }).value {
            return name
        }
        guard let fallback else { return nil }
        return await Task.detached(priority: .utility) { media.saveImage(fallback) }.value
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

    /// The user's choice. Taking an item out of a collection also means "do not put it back automatically".
    func toggle(_ collection: ItemCollection, for trend: Trend) {
        if let i = trend.collections.firstIndex(where: { $0.id == collection.id }) {
            trend.collections.remove(at: i)
            trend.dismissedCollectionIDs = Array(Set((trend.dismissedCollectionIDs ?? []) + [collection.id]))
        } else {
            trend.collections.append(collection)
            trend.dismissedCollectionIDs?.removeAll { $0 == collection.id }
        }
        save()
    }

    func toggle(_ collection: ItemCollection, for idea: Idea) {
        if let i = idea.collections.firstIndex(where: { $0.id == collection.id }) {
            idea.collections.remove(at: i)
            idea.dismissedCollectionIDs = Array(Set((idea.dismissedCollectionIDs ?? []) + [collection.id]))
        } else {
            idea.collections.append(collection)
            idea.dismissedCollectionIDs?.removeAll { $0 == collection.id }
        }
        save()
    }

    /// A suggestion the user declined: hidden from now on.
    func dismissSuggestion(_ collection: ItemCollection, for trend: Trend) {
        trend.dismissedCollectionIDs = Array(Set((trend.dismissedCollectionIDs ?? []) + [collection.id])); save()
    }

    func dismissSuggestion(_ collection: ItemCollection, for idea: Idea) {
        idea.dismissedCollectionIDs = Array(Set((idea.dismissedCollectionIDs ?? []) + [collection.id])); save()
    }

    private func candidates(excluding current: [ItemCollection], dismissed: [String]?) -> [CollectionMatcher.Candidate] {
        let skip = Set(current.map(\.id) + (dismissed ?? []))
        return allCollections().filter { !skip.contains($0.id) }.map { .init(id: $0.id, name: $0.name) }
    }

    /// Collections an item fits but is not in yet: confident ones and plain suggestions, best first.
    func collectionMatches(for trend: Trend) -> [CollectionMatcher.Match] {
        CollectionMatcher.matches(for: trend.classifierInput, in: candidates(excluding: trend.collections, dismissed: trend.dismissedCollectionIDs))
    }

    func collectionMatches(for idea: Idea) -> [CollectionMatcher.Match] {
        CollectionMatcher.matches(for: idea.classifierInput, in: candidates(excluding: idea.collections, dismissed: idea.dismissedCollectionIDs))
    }

    /// Adds a freshly saved item to existing collections it clearly belongs to (at most two).
    func autoCollect(trend: Trend) {
        let byID = Dictionary(uniqueKeysWithValues: allCollections().map { ($0.id, $0) })
        var added = 0
        for m in collectionMatches(for: trend) where m.confident && added < 2 {
            if let c = byID[m.id] { trend.collections.append(c); added += 1 }
        }
        if added > 0 { save() }
    }

    func autoCollect(idea: Idea, extra: Classifier.Input? = nil) {
        let byID = Dictionary(uniqueKeysWithValues: allCollections().map { ($0.id, $0) })
        var input = idea.classifierInput
        if let extra { input.hashtags += extra.hashtags; input.keywords += extra.keywords; input.place = input.place ?? extra.place }
        var added = 0
        for m in CollectionMatcher.matches(for: input, in: candidates(excluding: idea.collections, dismissed: idea.dismissedCollectionIDs))
            where m.confident && added < 2 {
            if let c = byID[m.id] { idea.collections.append(c); added += 1 }
        }
        if added > 0 { save() }
    }

    /// The theme a collection shows: the user's choice, or one derived from its name and items.
    func theme(of collection: ItemCollection) -> CollectionTheme {
        if let raw = collection.themeRaw, let t = CollectionTheme(rawValue: raw), t != .auto { return t }
        let items = collection.trends.prefix(40).map(\.classifierInput) + collection.ideas.prefix(20).map(\.classifierInput)
        return ThemeDetector.theme(name: collection.name, itemTexts: Array(items))
    }

    func setTheme(_ theme: CollectionTheme, for collection: ItemCollection) {
        collection.themeRaw = theme == .auto ? nil : theme.rawValue
        save()
    }
}
