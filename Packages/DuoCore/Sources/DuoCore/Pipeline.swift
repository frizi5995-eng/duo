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
}

public enum UserAgent {
    /// Mobile Safari: Instagram, TikTok's mobile page with embedded post data, Pinterest, most shops.
    public static let iPhone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.5 Mobile/15E148 Safari/604.1"
    /// Link-preview fetchers: sites that hide Open Graph tags from browsers still serve them to messengers.
    public static let preview = "WhatsApp/2.23.20.0"
    public static let crawler = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"
}

/// Turns a pasted link into metadata using each platform's public mechanisms:
/// oEmbed where it exists, Open Graph / JSON-LD otherwise. No keys, no login.
public struct MetadataPipeline: Sendable {
    let http: HTTPFetching
    let acceptLanguage: String

    public init(http: HTTPFetching, acceptLanguage: String = "en-US,en;q=0.9") {
        self.http = http
        self.acceptLanguage = acceptLanguage
    }

    public func resolve(_ url: URL) async -> MetadataResolution {
        var link = LinkClassifier.classify(url)
        var md = LinkMetadata()
        var reached = false
        var candidates: [URL] = []

        switch link.platform {
        case .youtube:
            if let id = link.contentID {
                let isShort = link.url.path.contains("/shorts/")
                candidates = MetadataExtractor.youtubeThumbnails(videoID: id, isShort: isShort)
                var oembed = URLComponents(string: "https://www.youtube.com/oembed")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString), URLQueryItem(name: "format", value: "json")]
                if let r = await fetch(oembed.url!, userAgent: UserAgent.iPhone) {
                    reached = true
                    if r.status == 200, let o = MetadataExtractor.fromOEmbed(r.body) {
                        md.fillMissing(from: o)
                        if let thumb = o.imageURL { candidates.append(thumb) }
                    } else if r.status == 404 || r.status == 400 || r.status == 403 {
                        md.isUnavailable = true
                    }
                }
            }
            if !md.isUnavailable, md.title == nil || md.summary == nil {
                if let page = await fetchHTML(link.url, userAgent: UserAgent.preview) {
                    reached = true
                    if page.status == 200 {
                        var fromPage = MetadataExtractor.fromHTML(page.html, platform: .youtube, pageURL: page.finalURL)
                        // The generic YouTube page describes the site, not a video.
                        if fromPage.title == "YouTube" || fromPage.title == "- YouTube" { fromPage = LinkMetadata() }
                        if let img = fromPage.imageURL { candidates.append(img) }
                        md.fillMissing(from: fromPage)
                    }
                }
            }
            md.siteName = "YouTube"

        case .tiktok:
            if let page = await fetchHTML(link.url, userAgent: UserAgent.iPhone) {
                reached = true
                link = reclassified(link, finalURL: page.finalURL)
                if page.status == 200 {
                    md = MetadataExtractor.fromHTML(page.html, platform: .tiktok, pageURL: page.finalURL)
                } else if page.status == 404 {
                    md.isUnavailable = true
                }
            }
            if !md.isUnavailable, md.imageURL == nil || md.author == nil {
                // Link-preview answer: small page with og:image and "TikTok · Author".
                if let page = await fetchHTML(link.url, userAgent: UserAgent.preview) {
                    reached = true
                    link = reclassified(link, finalURL: page.finalURL)
                    if page.status == 200 {
                        md.fillMissing(from: MetadataExtractor.fromHTML(page.html, platform: .tiktok, pageURL: page.finalURL))
                    }
                }
            }
            if !md.isUnavailable, md.title == nil, link.contentID != nil {
                var oembed = URLComponents(string: "https://www.tiktok.com/oembed")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString)]
                if let r = await fetch(oembed.url!, userAgent: UserAgent.iPhone), r.status == 200,
                   let o = MetadataExtractor.fromOEmbed(r.body) {
                    reached = true
                    md.fillMissing(from: o)
                }
            }
            md.siteName = "TikTok"

        case .instagram:
            for agent in [UserAgent.iPhone, UserAgent.crawler] {
                guard let page = await fetchHTML(link.url, userAgent: agent, language: "en-US,en;q=0.9") else { continue }
                reached = true
                link = reclassified(link, finalURL: page.finalURL)
                guard page.status == 200 else {
                    if page.status == 404 { md.isUnavailable = true; break }
                    continue
                }
                let parsed = MetadataExtractor.fromHTML(page.html, platform: .instagram, pageURL: page.finalURL)
                if parsed.hasContent { md = parsed; break }
                md.isUnavailable = parsed.isUnavailable
            }
            md.siteName = "Instagram"

        case .pinterest:
            if let page = await fetchHTML(link.url, userAgent: UserAgent.iPhone) {
                reached = true
                link = reclassified(link, finalURL: page.finalURL)
                if page.status == 200 {
                    md = MetadataExtractor.fromHTML(page.html, platform: .pinterest, pageURL: page.finalURL)
                } else if page.status == 404 {
                    md.isUnavailable = true
                }
            }
            if !md.hasContent, link.contentID != nil {
                var oembed = URLComponents(string: "https://www.pinterest.com/oembed.json")!
                oembed.queryItems = [URLQueryItem(name: "url", value: link.url.absoluteString)]
                if let r = await fetch(oembed.url!, userAgent: UserAgent.iPhone) {
                    reached = true
                    if r.status == 200, var o = MetadataExtractor.fromOEmbed(r.body), o.hasContent {
                        if let img = o.imageURL { o.imageURL = MetadataExtractor.upgradePinterestImage(img) }
                        md = o
                        md.isUnavailable = false
                    }
                }
            }
            md.siteName = "Pinterest"

        case .web:
            // Shops differ in which visitor they answer; stop at the first answer that has a title and a picture.
            for agent in [UserAgent.iPhone, UserAgent.preview, UserAgent.crawler] {
                guard let page = await fetchHTML(link.url, userAgent: agent) else { continue }
                reached = true
                guard page.status == 200 else {
                    if page.status == 404 || page.status == 410 { md.isUnavailable = true; break }
                    continue
                }
                let parsed = MetadataExtractor.fromHTML(page.html, platform: .web, pageURL: page.finalURL)
                md.fillMissing(from: parsed)
                if md.title != nil && md.imageURL != nil { break }
            }
            if md.siteName == nil { md.siteName = LinkClassifier.normalizedHost(link.url.host ?? "") }
        }

        if let img = md.imageURL, !candidates.contains(img) {
            // Platform covers found in the page beat generic guesses, except YouTube's vertical frame.
            if link.platform == .youtube { candidates.append(img) } else { candidates.insert(img, at: 0) }
        }
        return MetadataResolution(link: link, metadata: md, imageCandidates: candidates, reachedNetwork: reached)
    }

    // MARK: Requests

    private struct Page { let status: Int; let finalURL: URL; let html: String }

    private func fetch(_ url: URL, userAgent: String, language: String? = nil) async -> HTTPResponse? {
        let headers = [
            "User-Agent": userAgent,
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,application/json;q=0.9,*/*;q=0.8",
            "Accept-Language": language ?? acceptLanguage,
        ]
        return try? await http.get(url, headers: headers)
    }

    private func fetchHTML(_ url: URL, userAgent: String, language: String? = nil) async -> Page? {
        guard let r = await fetch(url, userAgent: userAgent, language: language) else { return nil }
        let html = r.status == 200 ? HTMLMetaParser.decodeText(r.body, contentType: r.contentType) : ""
        return Page(status: r.status, finalURL: r.finalURL, html: html)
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
