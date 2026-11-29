import Foundation

public struct HTTPResponse: Sendable {
    public let status: Int
    /// URL after redirects — this is how short links reveal their target.
    public let finalURL: URL
    public let body: Data
    public let contentType: String?

    public init(status: Int, finalURL: URL, body: Data, contentType: String?) {
        self.status = status; self.finalURL = finalURL; self.body = body; self.contentType = contentType
    }
}

/// The only thing the pipeline needs from the network. The app backs it with URLSession, tests with fixtures.
/// Implementations must stop following redirects after `FetchLimits.maxRedirects`, refuse redirects to addresses
/// `URLSafety` rejects, and stop reading after `maxBytes`.
public protocol HTTPFetching: Sendable {
    func get(_ url: URL, headers: [String: String]) async throws -> HTTPResponse
}

public struct MetadataResolution: Sendable {
    /// The link after redirects (short links become full ones, with their content id).
    public var link: ClassifiedLink
    public var metadata: LinkMetadata
    /// Cover candidates, best first. Signed CDN links expire, so the app downloads one right away.
    public var imageCandidates: [URL]
    /// False when not a single request succeeded (offline): the item is saved and can be refreshed later.
    public var reachedNetwork: Bool
    /// Number of HTTP requests this link needed (for measurements).
    public var requestCount: Int
    public var elapsed: TimeInterval
}

public enum UserAgent {
    /// Mobile Safari: Instagram, TikTok's mobile page with embedded post data, Pinterest, most shops.
    public static let iPhone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    /// Link-preview fetchers: sites that hide Open Graph tags from browsers still serve them to messengers.
    public static let preview = "WhatsApp/2.23.20.0"
    public static let crawler = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"
}

/// Turns a pasted link into metadata using each platform's public mechanisms:
/// platform adapters, oEmbed where it exists, JSON-LD / microdata / Open Graph / Twitter / RDFa / HTML otherwise.
/// No keys, no login, no bypassing of bot checks. Stops as soon as the important fields are filled.
public struct MetadataPipeline: Sendable {
    let http: HTTPFetching
    let acceptLanguage: String
    let language: TitleShortener.Language

    public init(http: HTTPFetching, acceptLanguage: String = "en-US,en;q=0.9", language: TitleShortener.Language = .ru) {
        self.http = http
        self.acceptLanguage = acceptLanguage
        self.language = language
    }

    /// Per-link request budget and counters.
    final class Session: @unchecked Sendable {
        var requests = 0
        var reached = false
        let lock = NSLock()
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard requests < FetchLimits.maxRequestsPerLink else { return false }
            requests += 1
            return true
        }
    }

    public func resolve(_ url: URL) async -> MetadataResolution {
        let started = Date()
        let session = Session()
        var link = LinkClassifier.classify(url)
        var md = LinkMetadata()
        var candidates: [URL] = []

        guard URLSafety.isAllowed(link.url) else {
            return MetadataResolution(link: link, metadata: md, imageCandidates: [], reachedNetwork: false, requestCount: 0, elapsed: 0)
        }

        switch link.platform {
        case .youtube:
            if let id = link.contentID {
                let isShort = link.url.path.contains("/shorts/")
                candidates = MetadataExtractor.youtubeThumbnails(videoID: id, isShort: isShort)
                var oembed = URLComponents(string: "https://www.youtube.com/oembed")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString), URLQueryItem(name: "format", value: "json")]
                if let r = await fetch(oembed.url!, agent: UserAgent.iPhone, session: session, maxBytes: FetchLimits.maxJSONBytes) {
                    if r.status == 200, let o = MetadataExtractor.fromOEmbed(r.body) {
                        md.fillMissing(from: o)
                        if let thumb = o.imageURL { candidates.append(thumb) }
                    } else if [400, 401, 403, 404].contains(r.status) {
                        md.isUnavailable = true
                    }
                }
            }
            if !md.isUnavailable, md.summary == nil || md.media.durationSeconds == nil {
                if let page = await page(link.url, agent: UserAgent.preview, session: session), page.status == 200 {
                    let fromPage = MetadataExtractor.extract(page.snapshot, platform: .youtube, language: language)
                    if let img = fromPage.imageURL { candidates.append(img) }
                    md.fillMissing(from: fromPage)
                }
            }
            md.siteName = "YouTube"

        case .tiktok:
            if let page = await page(link.url, agent: UserAgent.iPhone, session: session) {
                link = reclassified(link, finalURL: page.finalURL)
                if page.status == 200 { md = MetadataExtractor.extract(page.snapshot, platform: .tiktok, language: language); md.isBlocked = false }
                else if page.status == 404 { md.isUnavailable = true }
            }
            if !md.isUnavailable, md.imageURL == nil || md.author == nil || md.summary == nil {
                if let page = await page(link.url, agent: UserAgent.preview, session: session) {
                    link = reclassified(link, finalURL: page.finalURL)
                    if page.status == 200 { md.fillMissing(from: MetadataExtractor.extract(page.snapshot, platform: .tiktok, language: language)) }
                }
            }
            if !md.isUnavailable, md.title == nil, link.contentID != nil {
                var oembed = URLComponents(string: "https://www.tiktok.com/oembed")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString)]
                if let r = await fetch(oembed.url!, agent: UserAgent.iPhone, session: session, maxBytes: FetchLimits.maxJSONBytes),
                   r.status == 200, let o = MetadataExtractor.fromOEmbed(r.body) {
                    md.fillMissing(from: o)
                }
            }
            md.siteName = "TikTok"

        case .instagram:
            for agent in [UserAgent.iPhone, UserAgent.crawler] {
                guard let page = await page(link.url, agent: agent, session: session, language: "en-US,en;q=0.9") else { continue }
                link = reclassified(link, finalURL: page.finalURL)
                guard page.status == 200 else {
                    if page.status == 404 { md.isUnavailable = true; break }
                    continue
                }
                let parsed = MetadataExtractor.extract(page.snapshot, platform: .instagram, language: language)
                if parsed.hasContent { md = parsed; break }
                md.isUnavailable = parsed.isUnavailable
            }
            md.siteName = "Instagram"

        case .pinterest:
            if let page = await page(link.url, agent: UserAgent.iPhone, session: session) {
                link = reclassified(link, finalURL: page.finalURL)
                if page.status == 200 { md = MetadataExtractor.extract(page.snapshot, platform: .pinterest, language: language) }
                else if page.status == 404 { md.isUnavailable = true }
            }
            if !md.hasContent, link.contentID != nil {
                var oembed = URLComponents(string: "https://www.pinterest.com/oembed.json")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString)]
                if let r = await fetch(oembed.url!, agent: UserAgent.iPhone, session: session, maxBytes: FetchLimits.maxJSONBytes),
                   r.status == 200, var o = MetadataExtractor.fromOEmbed(r.body), o.hasContent {
                    if let img = o.imageURL { o.imageURL = MetadataExtractor.upgradePinterestImage(img) }
                    md = o
                    md.isUnavailable = false
                }
            }
            md.siteName = "Pinterest"

        case .web:
            md = await resolveWeb(&link, session: session)
        }

        if let img = md.imageURL, !candidates.contains(img) {
            // Covers found in the page beat generic guesses, except YouTube's vertical Shorts frame.
            if link.platform == .youtube { candidates.append(img) } else { candidates.insert(img, at: 0) }
        }
        for extra in md.extraImages where !candidates.contains(extra) && candidates.count < 6 { candidates.append(extra) }
        return MetadataResolution(link: link, metadata: md, imageCandidates: candidates, reachedNetwork: session.reached,
                                  requestCount: session.requests, elapsed: Date().timeIntervalSince(started))
    }

    /// Ordinary pages and shops: the first answer usually has everything; other visitors and the Shopify product
    /// JSON are only asked when something important is still missing.
    private func resolveWeb(_ link: inout ClassifiedLink, session: Session) async -> LinkMetadata {
        var md = LinkMetadata()
        var shopifyChecked = false
        var lastSnapshot: PageSnapshot?
        for agent in [UserAgent.iPhone, UserAgent.preview, UserAgent.crawler] {
            guard let page = await page(link.url, agent: agent, session: session) else { continue }
            guard page.status == 200 else {
                if page.status == 404 || page.status == 410 { md.isUnavailable = true; break }
                if [401, 403, 429, 503].contains(page.status), !md.hasContent { md.isBlocked = true }
                continue
            }
            let parsed = MetadataExtractor.extract(page.snapshot, platform: .web, language: language)
            if parsed.isBlocked { if !md.hasContent { md.isBlocked = true }; continue }
            md.isBlocked = false
            md.fillMissing(from: parsed)
            lastSnapshot = page.snapshot

            // Shopify: exact variant price and stock from the store's public product JSON.
            if !shopifyChecked, let jsonURL = ProductExtractor.shopifyJSONURL(for: page.finalURL, page: page.snapshot) {
                shopifyChecked = true
                let hasVariant = page.finalURL.query?.contains("variant=") ?? false
                if md.product?.price == nil || hasVariant || md.product?.price?.isRange == true,
                   let r = await fetch(jsonURL, agent: UserAgent.iPhone, session: session, maxBytes: FetchLimits.maxJSONBytes), r.status == 200,
                   let shop = ProductExtractor.fromShopifyJSON(r.body, pageURL: page.finalURL, currency: ProductExtractor.shopifyCurrency(page.snapshot)) {
                    var product = md.product ?? ProductDetails()
                    if shop.price != nil { product.price = shop.price; md.sources.append("shopify") }
                    if shop.sku != nil { product.sku = shop.sku }
                    if shop.size != nil { product.size = shop.size }
                    if shop.availability != .unknown { product.availability = shop.availability }
                    product.fillMissing(from: shop)
                    md.product = product
                    if md.fullTitle == nil, let n = shop.name { md.fullTitle = n; md.title = TitleShortener.shorten(n, brand: shop.brand, language: language) }
                    if md.imageURL == nil { md.imageURL = shop.images.first }
                }
            }
            if isComplete(md) { break }
        }
        if md.siteName == nil { md.siteName = LinkClassifier.normalizedHost(link.url.host ?? "") }
        _ = lastSnapshot
        return md
    }

    /// Good enough to stop asking: a product needs a name, a picture and a price; anything else a title and a picture.
    func isComplete(_ md: LinkMetadata) -> Bool {
        guard md.title != nil, md.imageURL != nil else { return false }
        if let p = md.product { return p.price?.isValid == true }
        return true
    }

    // MARK: Requests

    private struct Page {
        let status: Int
        let finalURL: URL
        let snapshot: PageSnapshot
    }

    private func fetch(_ url: URL, agent: String, session: Session, maxBytes: Int, language: String? = nil) async -> HTTPResponse? {
        guard URLSafety.isAllowed(url), session.take() else { return nil }
        let headers = [
            "User-Agent": agent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.9,*/*;q=0.8",
            "Accept-Language": language ?? acceptLanguage,
        ]
        guard let r = try? await http.get(url, headers: headers) else { return nil }
        session.reached = true
        guard URLSafety.isAllowed(r.finalURL) else { return nil }
        return r.body.count > maxBytes ? HTTPResponse(status: r.status, finalURL: r.finalURL, body: r.body.prefix(maxBytes), contentType: r.contentType) : r
    }

    private func page(_ url: URL, agent: String, session: Session, language: String? = nil) async -> Page? {
        guard let r = await fetch(url, agent: agent, session: session, maxBytes: FetchLimits.maxPageBytes, language: language) else { return nil }
        let type = (r.contentType ?? "text/html").lowercased()
        let isHTML = type.contains("html") || type.contains("xml") || type.contains("text/plain") || r.body.isEmpty
        let html = (r.status == 200 && isHTML) ? HTMLMetaParser.decodeText(r.body, contentType: r.contentType) : ""
        return Page(status: isHTML ? r.status : 415, finalURL: r.finalURL, snapshot: PageParser.parse(html: html, url: r.finalURL))
    }

    /// After a redirect the link may finally carry its content id (vm.tiktok.com → /@user/video/123).
    private func reclassified(_ link: ClassifiedLink, finalURL: URL) -> ClassifiedLink {
        guard link.contentID == nil else { return link }
        let next = LinkClassifier.classify(finalURL)
        // Login walls and consent pages redirect elsewhere; only accept a redirect that stays on the platform.
        guard next.platform == link.platform, next.contentID != nil else { return link }
        return next
    }
}
