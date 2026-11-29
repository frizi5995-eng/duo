import Foundation

/// What Duo could learn about a link. Every field is optional: nothing is invented when a site stays silent.
public struct LinkMetadata: Equatable, Codable, Sendable {
    /// Card title: short product name or short caption title.
    public var title: String?
    /// The name exactly as the source gives it (kept for products whose card title was shortened).
    public var fullTitle: String?
    /// Caption or description as published by the author or the site.
    public var summary: String?
    public var author: String?
    public var imageURL: URL?
    /// More pictures of the same product, best first (without `imageURL`).
    public var extraImages: [URL] = []
    public var siteName: String?
    public var product: ProductDetails?
    public var media = MediaDetails()
    /// Page keywords / tags (meta keywords, article:tag) — classification input only.
    public var keywords: [String] = []
    /// True when the platform clearly reports the post as deleted, private or nonexistent.
    public var isUnavailable: Bool
    /// True when the site answered with a bot check or login wall instead of the page.
    public var isBlocked = false
    /// Which extraction layers contributed (for diagnostics and measurements).
    public var sources: [String] = []

    public init(title: String? = nil, summary: String? = nil, author: String? = nil, imageURL: URL? = nil,
                siteName: String? = nil, isUnavailable: Bool = false) {
        self.title = title; self.summary = summary; self.author = author; self.imageURL = imageURL
        self.siteName = siteName; self.isUnavailable = isUnavailable
    }

    public var priceText: String? { product?.price?.displayText }
    public var price: PriceInfo? { product?.price }

    public var hasContent: Bool {
        title != nil || summary != nil || author != nil || imageURL != nil || product?.price != nil
    }

    /// Keeps existing values and fills only the gaps.
    public mutating func fillMissing(from other: LinkMetadata) {
        if title == nil { title = other.title }
        if fullTitle == nil { fullTitle = other.fullTitle }
        if summary == nil { summary = other.summary }
        if author == nil { author = other.author }
        if imageURL == nil { imageURL = other.imageURL }
        for u in other.extraImages where u != imageURL && !extraImages.contains(u) && extraImages.count < 5 { extraImages.append(u) }
        if siteName == nil { siteName = other.siteName }
        if let p = other.product {
            if product == nil { product = p } else { product!.fillMissing(from: p) }
        }
        media.fillMissing(from: other.media)
        for k in other.keywords where !keywords.contains(k) && keywords.count < 30 { keywords.append(k) }
        for s in other.sources where !sources.contains(s) { sources.append(s) }
    }

    /// Classification input built from everything the source said.
    public var classifierInput: Classifier.Input {
        Classifier.Input(title: fullTitle ?? title, text: summary, hashtags: media.hashtags, keywords: keywords, place: media.place)
    }
}

public enum MetadataExtractor {

    // MARK: oEmbed

    /// Decodes a standard oEmbed JSON answer (YouTube, Pinterest, TikTok).
    public static func fromOEmbed(_ data: Data) -> LinkMetadata? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var md = LinkMetadata()
        // oEmbed titles of videos are captions: the card gets the short form, the caption stays complete.
        if let raw = cleanCaption(obj["title"] as? String) {
            md.fullTitle = raw
            let short = TextTools.shortCaptionTitle(raw, limit: 90)
            md.title = short.isEmpty ? clean(raw) : short
        }
        md.author = clean(obj["author_name"] as? String)
        md.siteName = clean(obj["provider_name"] as? String)
        if let t = obj["thumbnail_url"] as? String, let u = URL(string: t) { md.imageURL = u }
        if md.hasContent { md.sources = ["oembed"] }
        return md
    }

    // MARK: HTML

    public static func fromHTML(_ html: String, platform: LinkPlatform, pageURL: URL, language: TitleShortener.Language = .ru) -> LinkMetadata {
        extract(PageParser.parse(html: html, url: pageURL), platform: platform, language: language)
    }

    public static func extract(_ page: PageSnapshot, platform: LinkPlatform, language: TitleShortener.Language = .ru) -> LinkMetadata {
        let rawTitle = page.first("og:title", "twitter:title") ?? page.title
        if Interstitial.isGate(title: page.title ?? rawTitle, html: page.html, hasContentMetadata: page.hasContentMetadata, finalURL: page.url) {
            var md = LinkMetadata()
            md.isBlocked = true
            // Instagram serves an empty shell for removed posts; that is "unavailable", not "blocked".
            if platform == .instagram { md.isUnavailable = true; md.isBlocked = false }
            return md
        }
        switch platform {
        case .instagram: return instagram(page)
        case .tiktok: return tiktok(page)
        case .pinterest: return pinterest(page, language: language)
        case .youtube:
            var md = generic(page, language: language, allowProduct: false)
            md.media.fillMissing(from: MediaAdapters.youtube(page))
            // The YouTube home page describes the site, not a video.
            if md.title == "YouTube" || md.title == "- YouTube" { md.title = nil; md.summary = nil }
            return md
        case .web:
            return generic(page, language: language, allowProduct: true)
        }
    }

    static func generic(_ page: PageSnapshot, language: TitleShortener.Language, allowProduct: Bool) -> LinkMetadata {
        var md = LinkMetadata()
        var sources: [String] = []
        let media = MediaAdapters.jsonLDMedia(page)
        let product = allowProduct ? merged(ProductExtractor.extract(page), ProductExtractor.amazon(page)) : nil

        // Title: product name → video/article name → Open Graph → Twitter → microdata → <title> → <h1>.
        let siteName = clean(page.first("og:site_name", "application-name", "twitter:site"))?.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let titleCandidates: [(String?, String)] = [
            (product?.name, "jsonld"), (media.title, "jsonld"), (page.first("og:title"), "og"), (page.first("twitter:title"), "twitter"),
            (firstMicrodata(page, "name"), "microdata"), (page.rdfa["schema:name"] ?? page.rdfa["dc:title"], "rdfa"),
            (page.title, "html"), (page.h1, "html"),
        ]
        if let found = titleCandidates.first(where: { clean($0.0) != nil }), let t = clean(found.0) {
            md.fullTitle = stripSiteSuffix(t, siteName: siteName, host: page.url.host)
            sources.append(found.1)
            // A bare <title> often carries breadcrumbs ("Name - Category - Category - Shop -"); the page's <h1> is
            // the same name without them.
            if found.1 == "html", let h1 = clean(page.h1)?.replacingOccurrences(of: "\\s*\\([^)]*\\)\\s*$", with: "", options: .regularExpression),
               h1.count >= 3, let current = md.fullTitle, current.count > h1.count + 3,
               current.lowercased().hasPrefix(h1.lowercased()) {
                md.fullTitle = h1
            }
            // Shops often give a bare model name in JSON-LD ("BILLY") and the descriptive one in Open Graph
            // ("BILLY grāmatplaukts, baltā krāsā"): prefer the longer title when it contains the short one.
            if let og = clean(page.first("og:title")).map({ stripSiteSuffix($0, siteName: siteName, host: page.url.host) }),
               let current = md.fullTitle, og.count > current.count, og.lowercased().contains(current.lowercased()), og.count <= 200 {
                md.fullTitle = og
            }
        }
        md.summary = clean(page.first("og:description", "twitter:description", "description") ?? media.text)
        md.author = clean(page.first("author", "article:author") ?? media.author)
        if let a = md.author, a.lowercased().hasPrefix("http") || a.allSatisfy({ $0.isNumber }) { md.author = nil }
        md.siteName = siteName ?? LinkClassifier.normalizedHost(page.url.host ?? "")

        // Pictures: product images → og:image → twitter:image → microdata/JSON-LD → first large content image.
        var images: [(URL, String)] = []
        for key in ["og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"] {
            for raw in page.metaAll[key] ?? [] { if let u = page.resolve(raw) { images.append((u, key.hasPrefix("og") ? "og" : "twitter")) } }
        }
        for u in product?.images ?? [] { images.append((u, "jsonld")) }
        if let u = media.image { images.append((u, "jsonld")) }
        for raw in firstMicrodataAll(page, "image") { if let u = page.resolve(raw) { images.append((u, "microdata")) } }
        for u in page.images.prefix(3) { images.append((u, "html")) }
        var seen = Set<String>()
        let unique = images.filter { seen.insert(imageKey($0.0)).inserted && !looksLikeLogo($0.0) }
        if let first = unique.first {
            md.imageURL = upgradeImage(first.0)
            sources.append(first.1)
            md.extraImages = unique.dropFirst().prefix(4).map { upgradeImage($0.0) }
        }

        md.media.fillMissing(from: media.media)
        md.keywords = keywordList(page)

        if let product, product.price?.isValid == true || (page.first("og:type")?.lowercased().contains("product") ?? false) || product.name != nil && product.brand != nil {
            md.product = product
            if product.price?.isValid == true { sources.append("price") }
            let name = md.fullTitle ?? product.name
            md.fullTitle = name
            if let name { md.title = TitleShortener.shorten(name, brand: product.brand, language: language) }
        } else {
            md.title = md.fullTitle.map { TextTools.shortCaptionTitle($0, limit: 90) }
        }
        md.sources = sources
        return md
    }

    // MARK: Platforms

    /// Instagram puts author and caption into `og:title`:  `Author on Instagram: "caption"`.
    static func instagram(_ page: PageSnapshot) -> LinkMetadata {
        var md = LinkMetadata()
        md.siteName = "Instagram"
        md.imageURL = page.first("og:image").flatMap { page.resolve($0) }
        guard let rawTitle = page.first("og:title") else {
            md.isUnavailable = md.imageURL == nil
            return md
        }
        if let re = try? NSRegularExpression(pattern: #"^(.+?) (?:on Instagram|в Instagram|su Instagram|Instagram):\s*["“](.*?)["”]?\s*$"#, options: [.dotMatchesLineSeparators]) {
            let ns = rawTitle as NSString
            if let m = re.firstMatch(in: rawTitle, options: [], range: NSRange(location: 0, length: ns.length)) {
                md.author = clean(ns.substring(with: m.range(at: 1)))
                let caption = cleanCaption(ns.substring(with: m.range(at: 2)))
                md.summary = caption
                md.title = caption.map { TextTools.shortCaptionTitle($0) }
            }
        }
        if md.title == nil && md.author == nil {
            md.title = clean(rawTitle).map { TextTools.shortCaptionTitle($0) }
            md.summary = clean(page.first("og:description"))
        }
        md.media.hashtags = TextTools.hashtags(in: md.summary ?? "")
        md.sources = ["og"]
        return md
    }

    /// TikTok: the mobile page embeds the post as JSON; link-preview requests only get `og:title` = "TikTok · Author".
    static func tiktok(_ page: PageSnapshot) -> LinkMetadata {
        var md = LinkMetadata()
        md.siteName = "TikTok"
        if let post = MediaAdapters.tiktok(page) {
            md.isUnavailable = post.unavailable
            md.summary = post.caption
            md.title = post.caption.map { TextTools.shortCaptionTitle($0) }.flatMap { $0.isEmpty ? nil : $0 }
            md.author = post.author
            md.imageURL = post.cover
            md.media = post.media
            if post.caption != nil || post.cover != nil { md.sources.append("tiktok-data") }
        }
        if md.imageURL == nil { md.imageURL = page.first("og:image", "twitter:image").flatMap { page.resolve($0) } }
        if md.author == nil, let t = page.first("og:title", "twitter:title") {
            let parts = t.components(separatedBy: " · ")
            if parts.count == 2, parts[0] == "TikTok" { md.author = clean(parts[1]) }
            else if let r = t.range(of: " on TikTok") { md.author = clean(String(t[..<r.lowerBound])) }
        }
        if md.summary == nil, let d = clean(page.first("og:description", "twitter:description", "description")),
           !d.lowercased().hasPrefix("tiktok"), !d.lowercased().contains("make your day") {
            // Preview answers prefix the caption with like/comment counts: "12.1K likes, 4125 comments. “caption”".
            var caption = d
            if let r = d.range(of: #"[“"](.+)[”"]\s*$"#, options: .regularExpression) {
                caption = String(d[r]).trimmingCharacters(in: CharacterSet(charactersIn: "“”\" "))
            }
            md.summary = caption
            md.title = TextTools.shortCaptionTitle(caption)
        }
        if md.media.hashtags.isEmpty, let s = md.summary { md.media.hashtags = TextTools.hashtags(in: s) }
        if md.imageURL != nil, !md.sources.contains("tiktok-data") { md.sources.append("og") }
        return md
    }

    static func pinterest(_ page: PageSnapshot, language: TitleShortener.Language) -> LinkMetadata {
        var md = generic(page, language: language, allowProduct: false)
        md.siteName = "Pinterest"
        md.product = nil
        if md.fullTitle == nil && md.imageURL == nil { md.isUnavailable = true }
        // "Title | tag one, tag two, …" → keep the title, the tags become keywords.
        if let t = md.fullTitle, let bar = t.range(of: " | ") {
            let head = String(t[t.startIndex..<bar.lowerBound])
            md.keywords += t[bar.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !head.isEmpty { md.fullTitle = head; md.title = TextTools.shortCaptionTitle(head) }
        }
        if let img = md.imageURL { md.imageURL = upgradePinterestImage(img) }
        md.media.hashtags = TextTools.hashtags(in: [md.summary, md.fullTitle].compactMap { $0 }.joined(separator: " "))
        return md
    }

    // MARK: Images

    /// Static covers for a YouTube video, best first. `oar2` is the vertical frame used for Shorts.
    public static func youtubeThumbnails(videoID: String, isShort: Bool) -> [URL] {
        let names = isShort ? ["oar2.jpg", "maxresdefault.jpg", "hqdefault.jpg"] : ["maxresdefault.jpg", "sddefault.jpg", "hqdefault.jpg"]
        return names.compactMap { URL(string: "https://i.ytimg.com/vi/\(videoID)/\($0)") }
    }

    /// Pinterest serves the same picture in several widths; 736 is the largest one that is always present.
    public static func upgradePinterestImage(_ url: URL) -> URL {
        let s = url.absoluteString
        guard s.contains("i.pinimg.com/") else { return url }
        for size in ["/236x/", "/474x/", "/564x/"] where s.contains(size) {
            return URL(string: s.replacingOccurrences(of: size, with: "/736x/")) ?? url
        }
        return url
    }

    /// Shops often link a thumbnail; ask for a larger rendition where the URL pattern says how.
    static func upgradeImage(_ url: URL) -> URL {
        var s = url.absoluteString
        if s.contains("i.pinimg.com/") { return upgradePinterestImage(url) }
        if s.contains("cdn.shopify.com"), let r = s.range(of: "_(\\d{2,4}x\\d{0,4}|\\d{2,4}x|small|medium|compact|thumb)(?=\\.)", options: .regularExpression) {
            s.replaceSubrange(r, with: "_1200x")
            return URL(string: s) ?? url
        }
        return url
    }

    static func imageKey(_ url: URL) -> String {
        var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        comps?.query = nil
        return comps?.url?.absoluteString.lowercased() ?? url.absoluteString.lowercased()
    }

    static func looksLikeLogo(_ url: URL) -> Bool {
        let s = url.absoluteString.lowercased()
        return s.contains("/logo") || s.contains("logo.") || s.contains("favicon") || s.hasSuffix(".svg") || s.contains("/og-default") || s.contains("placeholder")
    }

    // MARK: Helpers

    static func merged(_ a: ProductDetails?, _ b: ProductDetails?) -> ProductDetails? {
        guard var x = a else { return b }
        if let y = b { x.fillMissing(from: y) }
        return x
    }

    static func firstMicrodata(_ page: PageSnapshot, _ key: String) -> String? {
        page.microdata.lazy.compactMap { $0.value(key) }.first
    }

    static func firstMicrodataAll(_ page: PageSnapshot, _ key: String) -> [String] {
        page.microdata.flatMap { $0.properties[key] ?? [] }
    }

    static func keywordList(_ page: PageSnapshot) -> [String] {
        var out: [String] = []
        if let kw = page.first("keywords", "news_keywords") {
            out += kw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0.count < 40 }
        }
        out += (page.metaAll["article:tag"] ?? []) + (page.metaAll["video:tag"] ?? []) + (page.metaAll["og:video:tag"] ?? [])
        return Array(out.prefix(20))
    }

    /// "Name | Shop", "Name - Shop", "Name – Shop.lv": drops the trailing segment that names the site.
    static func stripSiteSuffix(_ title: String, siteName: String?, host: String?) -> String {
        // The registrable name of the host: "en.zalando.de" → "zalando", "www.notino.co.uk" → "notino".
        let labels = LinkClassifier.normalizedHost(host ?? "").lowercased().split(separator: ".").map(String.init)
        var hostWord = labels.count >= 2 ? labels[labels.count - 2] : (labels.first ?? "")
        if labels.count >= 3, ["co", "com", "org", "net", "gov", "ac"].contains(hostWord) { hostWord = labels[labels.count - 3] }
        let site = siteName?.lowercased() ?? ""
        for sep in [" | ", " – ", " — ", " - ", " :: ", " · "] {
            guard let r = title.range(of: sep, options: .backwards) else { continue }
            let tail = title[r.upperBound...].lowercased().trimmingCharacters(in: .whitespaces)
            let head = String(title[..<r.lowerBound])
            guard head.count >= 3 else { continue }
            let tailCompact = tail.replacingOccurrences(of: " ", with: "")
            if (!site.isEmpty && (tail == site || tail.contains(site) || site.contains(tail)))
                || (!hostWord.isEmpty && hostWord.count >= 3 && tailCompact.contains(hostWord))
                || tail.hasSuffix(".lv") || tail.hasSuffix(".com") || tail.hasSuffix(".de") || tail.hasSuffix(".co.uk") {
                return stripSiteSuffix(head, siteName: siteName, host: host)
            }
        }
        return title
    }

    /// Like `clean`, but keeps line breaks: the first line of a caption is its title.
    static func cleanCaption(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = HTMLMetaParser.decodeEntities(s)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: " *\\n *", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = HTMLMetaParser.decodeEntities(s)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// First line of a caption, cut at a word boundary, without a trailing hashtag wall. (1.x API)
    public static func shortTitle(_ caption: String) -> String {
        TextTools.shortCaptionTitle(caption, limit: 80)
    }
}
