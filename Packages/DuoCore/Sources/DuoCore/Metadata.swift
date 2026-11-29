import Foundation

/// What Duo could learn about a link. Every field is optional: nothing is invented when a site stays silent.
public struct LinkMetadata: Equatable, Codable, Sendable {
    public var title: String?
    /// Caption or description as published by the author or the site.
    public var summary: String?
    public var author: String?
    public var imageURL: URL?
    public var siteName: String?
    /// Ready-to-show price such as "129,99 €".
    public var priceText: String?
    /// True when the platform clearly reports the post as deleted, private or nonexistent.
    public var isUnavailable: Bool

    public init(title: String? = nil, summary: String? = nil, author: String? = nil, imageURL: URL? = nil,
                siteName: String? = nil, priceText: String? = nil, isUnavailable: Bool = false) {
        self.title = title; self.summary = summary; self.author = author; self.imageURL = imageURL
        self.siteName = siteName; self.priceText = priceText; self.isUnavailable = isUnavailable
    }

    public var hasContent: Bool {
        title != nil || summary != nil || author != nil || imageURL != nil || priceText != nil
    }

    /// Keeps existing values and fills only the gaps.
    public mutating func fillMissing(from other: LinkMetadata) {
        if title == nil { title = other.title }
        if summary == nil { summary = other.summary }
        if author == nil { author = other.author }
        if imageURL == nil { imageURL = other.imageURL }
        if siteName == nil { siteName = other.siteName }
        if priceText == nil { priceText = other.priceText }
    }
}

public enum MetadataExtractor {

    // MARK: oEmbed

    /// Decodes a standard oEmbed JSON answer (YouTube, Pinterest, TikTok).
    public static func fromOEmbed(_ data: Data) -> LinkMetadata? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var md = LinkMetadata()
        md.title = clean(obj["title"] as? String)
        md.author = clean(obj["author_name"] as? String)
        md.siteName = clean(obj["provider_name"] as? String)
        if let t = obj["thumbnail_url"] as? String, let u = URL(string: t) { md.imageURL = u }
        return md
    }

    // MARK: HTML

    public static func fromHTML(_ html: String, platform: LinkPlatform, pageURL: URL) -> LinkMetadata {
        let page = HTMLMetaParser.parse(html)
        switch platform {
        case .instagram: return instagram(page)
        case .tiktok: return tiktok(page, pageURL: pageURL)
        case .pinterest: return pinterest(page, pageURL: pageURL)
        case .youtube, .web: return generic(page, pageURL: pageURL)
        }
    }

    static func generic(_ page: HTMLMeta, pageURL: URL) -> LinkMetadata {
        var md = LinkMetadata()
        md.title = clean(page.first("og:title", "twitter:title")) ?? clean(page.title)
        md.summary = clean(page.first("og:description", "twitter:description", "description"))
        md.siteName = clean(page.first("og:site_name", "application-name"))
        md.author = clean(page.first("author", "article:author"))
        if let author = md.author, author.lowercased().hasPrefix("http") { md.author = nil }
        md.imageURL = resolve(page.first("og:image:secure_url", "og:image", "twitter:image", "twitter:image:src"), against: pageURL)

        let ld = JSONLD.scan(page.jsonLD)
        if md.title == nil { md.title = clean(ld.name) }
        if md.summary == nil { md.summary = clean(ld.description) }
        if md.imageURL == nil { md.imageURL = resolve(ld.image, against: pageURL) }
        if md.author == nil { md.author = clean(ld.author) }

        // Price: structured data first, then the Open Graph product tags.
        var amount = ld.price
        var currency = ld.currency
        if amount == nil {
            amount = page.first("product:price:amount", "og:price:amount", "product:sale_price:amount", "price")
            currency = page.first("product:price:currency", "og:price:currency", "product:sale_price:currency", "pricecurrency") ?? currency
        }
        if let amount { md.priceText = PriceText.format(amount: amount, currency: currency) }
        return md
    }

    /// Instagram puts author and caption into `og:title`:  `Author on Instagram: "caption"`.
    static func instagram(_ page: HTMLMeta) -> LinkMetadata {
        var md = LinkMetadata()
        md.siteName = "Instagram"
        md.imageURL = page.first("og:image").flatMap { URL(string: $0) }
        guard let rawTitle = page.first("og:title") else {
            md.isUnavailable = md.imageURL == nil
            return md
        }
        if let re = try? NSRegularExpression(pattern: #"^(.+?) on Instagram:\s*["“](.*?)["”]?\s*$"#, options: [.dotMatchesLineSeparators]) {
            let ns = rawTitle as NSString
            if let m = re.firstMatch(in: rawTitle, options: [], range: NSRange(location: 0, length: ns.length)) {
                md.author = clean(ns.substring(with: m.range(at: 1)))
                let caption = clean(ns.substring(with: m.range(at: 2)))
                md.summary = caption
                md.title = caption.map(shortTitle)
            }
        }
        if md.title == nil && md.author == nil {
            // Unknown title shape (other language, new format): keep it as it is.
            md.title = clean(rawTitle).map(shortTitle)
            md.summary = clean(page.first("og:description"))
        }
        return md
    }

    /// TikTok: the mobile page embeds the post as JSON; link-preview requests only get `og:title` = "TikTok · Author".
    static func tiktok(_ page: HTMLMeta, pageURL: URL) -> LinkMetadata {
        var md = LinkMetadata()
        md.siteName = "TikTok"
        if let raw = page.dataScripts["__UNIVERSAL_DATA_FOR_REHYDRATION__"],
           let root = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
           let scope = root["__DEFAULT_SCOPE__"] as? [String: Any] {
            for key in ["webapp.reflow.video.detail", "webapp.video-detail", "webapp.reflow.photo.detail", "webapp.photo-detail"] {
                guard let detail = scope[key] as? [String: Any] else { continue }
                if let status = detail["statusCode"] as? Int, status != 0 { md.isUnavailable = true }
                guard let item = (detail["itemInfo"] as? [String: Any])?["itemStruct"] as? [String: Any] else { continue }
                let caption = clean(item["desc"] as? String)
                md.summary = caption
                md.title = caption.map(shortTitle)
                if let author = item["author"] as? [String: Any] {
                    md.author = clean(author["nickname"] as? String) ?? clean(author["uniqueId"] as? String)
                }
                if let video = item["video"] as? [String: Any] {
                    for coverKey in ["cover", "originCover", "dynamicCover"] {
                        if let c = video[coverKey] as? String, let u = URL(string: c) { md.imageURL = u; break }
                    }
                }
                if md.imageURL == nil, let post = item["imagePost"] as? [String: Any],
                   let cover = post["cover"] as? [String: Any], let list = cover["imageURL"] as? [String: Any],
                   let urls = list["urlList"] as? [String], let first = urls.first, let u = URL(string: first) {
                    md.imageURL = u
                }
                md.isUnavailable = false
                break
            }
        }
        if md.imageURL == nil { md.imageURL = page.first("og:image", "twitter:image").flatMap { URL(string: $0) } }
        if md.author == nil, let t = page.first("og:title", "twitter:title") {
            // "TikTok · Author"
            let parts = t.components(separatedBy: " · ")
            if parts.count == 2, parts[0] == "TikTok" { md.author = clean(parts[1]) }
        }
        if md.summary == nil, let d = clean(page.first("og:description", "twitter:description", "description")),
           !d.lowercased().hasPrefix("tiktok") {
            md.summary = d
            md.title = shortTitle(d)
        }
        return md
    }

    static func pinterest(_ page: HTMLMeta, pageURL: URL) -> LinkMetadata {
        var md = generic(page, pageURL: pageURL)
        md.siteName = "Pinterest"
        md.priceText = nil
        if md.title == nil && md.imageURL == nil { md.isUnavailable = true }
        // "Title | tag one, tag two, …" → keep the title, the tags stay in the description.
        if let t = md.title, let bar = t.range(of: " | ") {
            let head = String(t[t.startIndex..<bar.lowerBound])
            if !head.isEmpty { md.title = head }
        }
        if let img = md.imageURL { md.imageURL = upgradePinterestImage(img) }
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

    // MARK: Helpers

    static func clean(_ s: String?) -> String? {
        guard let s else { return nil }
        let t = HTMLMetaParser.decodeEntities(s).trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    /// First line of a caption, cut at a word boundary, without a trailing hashtag wall.
    public static func shortTitle(_ caption: String) -> String {
        var line = caption.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? caption
        line = line.trimmingCharacters(in: .whitespaces)
        // Drop trailing hashtags: "Great idea #fyp #couple" → "Great idea"
        var words = line.split(separator: " ").map(String.init)
        while let last = words.last, last.hasPrefix("#"), words.count > 1 { words.removeLast() }
        line = words.joined(separator: " ")
        let limit = 80
        guard line.count > limit else { return line }
        let cut = String(line.prefix(limit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > 40 {
            return String(cut[cut.startIndex..<space]) + "…"
        }
        return cut + "…"
    }

    static func resolve(_ s: String?, against base: URL) -> URL? {
        guard var s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        if let u = URL(string: s), u.scheme != nil { return u }
        return URL(string: s, relativeTo: base)?.absoluteURL
    }
}

// MARK: - JSON-LD

/// The handful of schema.org fields that matter for a preview: Product (name, image, price) and VideoObject.
struct JSONLD {
    var name: String?
    var description: String?
    var image: String?
    var author: String?
    var price: String?
    var currency: String?

    static func scan(_ blocks: [String]) -> JSONLD {
        var out = JSONLD()
        for block in blocks {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(block.utf8), options: [.fragmentsAllowed]) else { continue }
            visit(obj, into: &out, depth: 0)
        }
        return out
    }

    private static func visit(_ node: Any, into out: inout JSONLD, depth: Int) {
        guard depth < 6 else { return }
        if let arr = node as? [Any] {
            for item in arr { visit(item, into: &out, depth: depth + 1) }
            return
        }
        guard let dict = node as? [String: Any] else { return }
        if let graph = dict["@graph"] { visit(graph, into: &out, depth: depth + 1) }

        let types: [String] = {
            if let t = dict["@type"] as? String { return [t] }
            return dict["@type"] as? [String] ?? []
        }()
        let isProduct = types.contains(where: { $0 == "Product" || $0 == "ProductGroup" })
        let isMedia = types.contains(where: { ["VideoObject", "Article", "NewsArticle", "Recipe", "Movie", "Place", "Restaurant", "Event"].contains($0) })
        guard isProduct || isMedia else {
            if let main = dict["mainEntity"] { visit(main, into: &out, depth: depth + 1) }
            return
        }
        if out.name == nil { out.name = dict["name"] as? String ?? dict["headline"] as? String }
        if out.description == nil { out.description = dict["description"] as? String }
        if out.image == nil { out.image = imageString(dict["image"] ?? dict["thumbnailUrl"]) }
        if out.author == nil {
            if let a = dict["author"] as? [String: Any] { out.author = a["name"] as? String }
            else if let a = dict["author"] as? String { out.author = a }
            else if let b = dict["brand"] as? [String: Any] { out.author = b["name"] as? String }
        }
        if isProduct, out.price == nil, let offers = dict["offers"] {
            readOffer(offers, into: &out)
        }
    }

    private static func readOffer(_ node: Any, into out: inout JSONLD) {
        if let arr = node as? [Any] {
            for item in arr where out.price == nil { readOffer(item, into: &out) }
            return
        }
        guard let offer = node as? [String: Any] else { return }
        for key in ["price", "lowPrice", "highPrice"] {
            if let v = offer[key] {
                if let s = v as? String, !s.isEmpty { out.price = s; break }
                if let n = v as? NSNumber { out.price = n.stringValue; break }
            }
        }
        if out.price == nil, let spec = offer["priceSpecification"] { readOffer(spec, into: &out) }
        if out.currency == nil { out.currency = offer["priceCurrency"] as? String }
        if out.price == nil, let nested = offer["offers"] { readOffer(nested, into: &out) }
    }

    private static func imageString(_ node: Any?) -> String? {
        if let s = node as? String { return s }
        if let arr = node as? [Any] { return arr.lazy.compactMap { imageString($0) }.first }
        if let d = node as? [String: Any] { return d["url"] as? String ?? d["contentUrl"] as? String }
        return nil
    }
}

// MARK: - Price

public enum PriceText {
    static let symbols: [String: String] = [
        "EUR": "€", "USD": "$", "GBP": "£", "RUB": "₽", "RUR": "₽", "UAH": "₴", "PLN": "zł", "KZT": "₸",
        "CHF": "CHF", "SEK": "kr", "NOK": "kr", "DKK": "kr", "CZK": "Kč", "TRY": "₺", "JPY": "¥", "CNY": "¥",
        "BYN": "Br", "GEL": "₾", "AED": "AED", "ILS": "₪",
    ]

    /// "129.990" + "EUR" → "129,99 €".  "1299" + "RUB" → "1 299 ₽".  Unknown input is passed through untouched.
    public static func format(amount raw: String, currency: String?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = currency.map { symbols[$0.uppercased()] ?? $0.uppercased() }
        guard let value = parse(trimmed) else {
            return [trimmed, unit].compactMap { $0 }.joined(separator: " ")
        }
        // Two decimals only when the price has cents.
        let cents = Int((value * 100).rounded())
        let whole = cents / 100
        let frac = abs(cents % 100)
        var digits = String(abs(whole))
        var grouped = ""
        while digits.count > 3 {
            grouped = " " + String(digits.suffix(3)) + grouped
            digits = String(digits.dropLast(3))
        }
        grouped = digits + grouped
        var number = (whole < 0 ? "-" : "") + grouped
        if frac != 0 { number += "," + (frac < 10 ? "0\(frac)" : "\(frac)") }
        return [number, unit].compactMap { $0 }.joined(separator: " ")
    }

    /// Accepts "129.99", "129,99", "1 299,00", "1,299.00", "1.299,00".
    static func parse(_ s: String) -> Double? {
        var t = s.replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: " ", with: "")
        let allowed = CharacterSet(charactersIn: "0123456789.,-")
        guard !t.isEmpty, t.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        let lastDot = t.lastIndex(of: "."), lastComma = t.lastIndex(of: ",")
        if let d = lastDot, let c = lastComma {
            // The later separator is the decimal one.
            if d > c { t = t.replacingOccurrences(of: ",", with: "") }
            else { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        } else if lastComma != nil {
            let parts = t.components(separatedBy: ",")
            // "1,299" is a thousands separator, "129,99" a decimal comma.
            if parts.count == 2 && parts[1].count == 3 && parts[0].count <= 3 { t = parts.joined() }
            else { t = t.replacingOccurrences(of: ",", with: ".") }
        } else if lastDot != nil {
            let parts = t.components(separatedBy: ".")
            if parts.count > 2 { t = parts.joined() }
        }
        return Double(t)
    }
}
