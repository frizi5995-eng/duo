import Foundation

/// Where a saved link comes from. Drives metadata strategy and the suggested section.
public enum LinkPlatform: String, Codable, CaseIterable, Sendable {
    case tiktok, instagram, pinterest, youtube, web
}

/// A link after cleaning and classification.
public struct ClassifiedLink: Equatable, Sendable {
    /// URL with tracking parameters removed. This is what gets stored and opened.
    public let url: URL
    public let platform: LinkPlatform
    /// Platform content id (video id, shortcode, pin id) when it can be read from the URL.
    public let contentID: String?
    /// Stable key used for duplicate protection, e.g. `tiktok:7123…`, `instagram:Cabc…`, `web:example.com/item`.
    public let canonicalKey: String
    /// Short share links (vm.tiktok.com, pin.it, …) only reveal their content id after following redirects.
    public let isShortLink: Bool

    public init(url: URL, platform: LinkPlatform, contentID: String?, canonicalKey: String, isShortLink: Bool) {
        self.url = url; self.platform = platform; self.contentID = contentID
        self.canonicalKey = canonicalKey; self.isShortLink = isShortLink
    }
}

public enum LinkClassifier {

    // MARK: Finding a URL in pasted text

    /// Returns the first http(s) link found in arbitrary pasted text ("look at this https://… 😍").
    /// Also accepts a bare domain link such as `tiktok.com/@user/video/1`.
    public static func firstURL(in text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let m = firstMatch(#"https?://[^\s<>"']+"#, in: trimmed, options: [.caseInsensitive]) {
            return makeURL(stripTrailingPunctuation(m))
        }
        // Bare domain, no scheme: must look like host.tld/…, without spaces.
        if let m = firstMatch(#"(?:^|\s)((?:[a-z0-9-]+\.)+[a-z]{2,}(?:/[^\s<>"']*)?)"#, in: trimmed, options: [.caseInsensitive], group: 1) {
            let candidate = stripTrailingPunctuation(m)
            if candidate.contains("/") || isKnownHost(candidate.lowercased()) {
                return makeURL("https://" + candidate)
            }
        }
        return nil
    }

    private static func isKnownHost(_ host: String) -> Bool {
        let h = normalizedHost(host)
        return platform(forHost: h) != .web
    }

    private static func stripTrailingPunctuation(_ s: String) -> String {
        var out = s
        let junk = CharacterSet(charactersIn: ".,;:!?)]}»\"'…")
        while let last = out.unicodeScalars.last, junk.contains(last) {
            // Keep a closing parenthesis that belongs to the URL, e.g. …/Foo_(bar)
            if last == ")" && out.contains("(") { break }
            out = String(out.unicodeScalars.dropLast())
        }
        return out
    }

    private static func makeURL(_ s: String) -> URL? {
        if let u = URL(string: s), u.host != nil { return u }
        // Percent-encode stray characters (Cyrillic paths, spaces) and retry.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#%")
        if let enc = s.addingPercentEncoding(withAllowedCharacters: allowed), let u = URL(string: enc), u.host != nil { return u }
        return nil
    }

    // MARK: Classification

    public static func classify(_ rawURL: URL) -> ClassifiedLink {
        let url = upgradedToHTTPS(rawURL)
        let host = normalizedHost(url.host ?? "")
        let segments = url.path.split(separator: "/").map(String.init)
        let query = queryItems(url)

        switch platform(forHost: host) {
        case .tiktok:
            // /@user/video/<id>, /@user/photo/<id>
            if let i = segments.firstIndex(where: { $0 == "video" || $0 == "photo" }), i + 1 < segments.count,
               isDigits(segments[i + 1]) {
                let id = segments[i + 1]
                let user = segments.first(where: { $0.hasPrefix("@") }) ?? "@"
                let clean = makeURL("https://www.tiktok.com/\(user)/\(segments[i])/\(id)") ?? stripQuery(url)
                return ClassifiedLink(url: clean, platform: .tiktok, contentID: id, canonicalKey: "tiktok:\(id)", isShortLink: false)
            }
            // vm.tiktok.com/<code>, vt.tiktok.com/<code>, tiktok.com/t/<code>
            let code: String? = {
                if host == "vm.tiktok.com" || host == "vt.tiktok.com" { return segments.first }
                if segments.first == "t", segments.count > 1 { return segments[1] }
                return nil
            }()
            if let code {
                return ClassifiedLink(url: stripQuery(url), platform: .tiktok, contentID: nil, canonicalKey: "tiktok:s:\(code)", isShortLink: true)
            }
            return ClassifiedLink(url: stripQuery(url), platform: .tiktok, contentID: nil, canonicalKey: webKey(url), isShortLink: false)

        case .instagram:
            // /reel/<code>, /reels/<code>, /p/<code>, /tv/<code>, also /<user>/reel/<code>
            let kinds: Set<String> = ["reel", "reels", "p", "tv"]
            if segments.first == "share" {
                // instagram.com/share/reel/<token> or /share/<token>: a short link, the token is not the shortcode.
                let token = segments.last ?? ""
                return ClassifiedLink(url: stripQuery(url), platform: .instagram, contentID: nil, canonicalKey: "instagram:s:\(token)", isShortLink: true)
            }
            if let i = segments.firstIndex(where: { kinds.contains($0) }), i + 1 < segments.count {
                let code = segments[i + 1]
                let kind = segments[i] == "reels" ? "reel" : segments[i]
                let clean = makeURL("https://www.instagram.com/\(kind)/\(code)/") ?? stripQuery(url)
                return ClassifiedLink(url: clean, platform: .instagram, contentID: code, canonicalKey: "instagram:\(code)", isShortLink: false)
            }
            return ClassifiedLink(url: stripQuery(url), platform: .instagram, contentID: nil, canonicalKey: webKey(url), isShortLink: false)

        case .youtube:
            var id: String?
            var isShort = false
            if host == "youtu.be" {
                id = segments.first
            } else if let first = segments.first, ["shorts", "embed", "live", "v"].contains(first), segments.count > 1 {
                id = segments[1]; isShort = (first == "shorts")
            } else if segments.first == "watch" || segments.isEmpty {
                id = query.first(where: { $0.name == "v" })?.value
            }
            if let id, isYouTubeID(id) {
                let clean = makeURL(isShort ? "https://www.youtube.com/shorts/\(id)" : "https://www.youtube.com/watch?v=\(id)") ?? stripQuery(url)
                return ClassifiedLink(url: clean, platform: .youtube, contentID: id, canonicalKey: "youtube:\(id)", isShortLink: false)
            }
            return ClassifiedLink(url: cleaned(url), platform: .youtube, contentID: nil, canonicalKey: webKey(url), isShortLink: false)

        case .pinterest:
            if host == "pin.it", let code = segments.first {
                return ClassifiedLink(url: stripQuery(url), platform: .pinterest, contentID: nil, canonicalKey: "pinterest:s:\(code)", isShortLink: true)
            }
            if let i = segments.firstIndex(of: "pin"), i + 1 < segments.count {
                // /pin/<digits>/ or /pin/<slug>--<digits>/
                let raw = segments[i + 1]
                let id = raw.components(separatedBy: "--").last ?? raw
                if isDigits(id) {
                    let clean = makeURL("https://www.pinterest.com/pin/\(id)/") ?? stripQuery(url)
                    return ClassifiedLink(url: clean, platform: .pinterest, contentID: id, canonicalKey: "pinterest:\(id)", isShortLink: false)
                }
            }
            return ClassifiedLink(url: stripQuery(url), platform: .pinterest, contentID: nil, canonicalKey: webKey(url), isShortLink: false)

        case .web:
            let clean = cleaned(url)
            return ClassifiedLink(url: clean, platform: .web, contentID: nil, canonicalKey: webKey(clean), isShortLink: false)
        }
    }

    /// Lowercased host without `www.` / `m.` / `mobile.` prefixes.
    public static func normalizedHost(_ host: String) -> String {
        var h = host.lowercased()
        for prefix in ["www.", "m.", "mobile."] where h.hasPrefix(prefix) && h.count > prefix.count + 3 {
            h = String(h.dropFirst(prefix.count))
        }
        return h
    }

    public static func platform(forHost host: String) -> LinkPlatform {
        let h = normalizedHost(host)
        if h == "tiktok.com" || h.hasSuffix(".tiktok.com") { return .tiktok }
        if h == "instagram.com" || h.hasSuffix(".instagram.com") || h == "instagr.am" { return .instagram }
        if h == "youtube.com" || h.hasSuffix(".youtube.com") || h == "youtu.be" || h == "youtube-nocookie.com" { return .youtube }
        if h == "pin.it" || h == "pinterest.com" || h.hasPrefix("pinterest.") || h.contains(".pinterest.") { return .pinterest }
        return .web
    }

    // MARK: Cleaning

    private static let trackingExact: Set<String> = [
        "fbclid", "gclid", "gbraid", "wbraid", "yclid", "msclkid", "dclid", "igshid", "igsh", "ig_rid", "ig_mid",
        "mc_cid", "mc_eid", "_ga", "_gl", "srsltid", "si", "feature", "is_from_webapp", "sender_device",
        "sender_web_id", "_t", "_r", "share_app_id", "share_item_id", "share_link_id", "tt_from", "u_code",
        "sec_user_id", "sec_uid", "share_author_id", "sharer_language", "enable_checksum", "checksum",
        "preview_pb", "web_id", "is_copy_url", "social_sharing", "ref_src", "ref_url", "spm", "scm",
    ]

    /// Removes tracking parameters and the fragment. Keeps everything that can change the page content.
    public static func cleaned(_ url: URL) -> URL {
        guard var comps = URLComponents(url: upgradedToHTTPS(url), resolvingAgainstBaseURL: false) else { return url }
        comps.fragment = nil
        if let items = comps.queryItems {
            let kept = items.filter { item in
                let n = item.name.lowercased()
                return !(n.hasPrefix("utm_") || trackingExact.contains(n))
            }
            comps.queryItems = kept.isEmpty ? nil : kept
        }
        return comps.url ?? url
    }

    private static func stripQuery(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.query = nil; comps.fragment = nil
        return comps.url ?? url
    }

    private static func upgradedToHTTPS(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http", var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.scheme = "https"
        return comps.url ?? url
    }

    /// Duplicate key for ordinary pages: host + path (no trailing slash) + sorted non-tracking query.
    static func webKey(_ url: URL) -> String {
        let clean = cleaned(url)
        let host = normalizedHost(clean.host ?? "")
        var path = clean.path
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        if path == "/" { path = "" }
        let items = queryItems(clean).sorted { ($0.name, $0.value ?? "") < ($1.name, $1.value ?? "") }
        let query = items.isEmpty ? "" : "?" + items.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        return "web:\(host)\(path)\(query)"
    }

    private static func queryItems(_ url: URL) -> [URLQueryItem] {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    }

    private static func isDigits(_ s: String) -> Bool {
        !s.isEmpty && s.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    private static func isYouTubeID(_ s: String) -> Bool {
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return s.count >= 8 && s.count <= 16 && s.unicodeScalars.allSatisfy { ok.contains($0) }
    }

    // MARK: Regex helper

    static func firstMatch(_ pattern: String, in text: String, options: NSRegularExpression.Options = [], group: Int = 0) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)) else { return nil }
        let r = m.range(at: group)
        guard r.location != NSNotFound else { return nil }
        return ns.substring(with: r)
    }
}

/// Which section a pasted link most likely belongs to.
public enum SuggestedSection: String, Codable, Sendable {
    case trends, wishlist, ideas
}

public enum SectionSuggester {
    /// Video platforms → trends. Known shops or anything with a price → wishlist. Everything else → ideas.
    public static func suggest(for link: ClassifiedLink, hasPrice: Bool = false) -> SuggestedSection {
        switch link.platform {
        case .tiktok, .instagram, .youtube: return .trends
        case .pinterest: return .trends
        case .web:
            if hasPrice { return .wishlist }
            let host = LinkClassifier.normalizedHost(link.url.host ?? "")
            if shopHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) || host.hasPrefix($0 + ".") }) { return .wishlist }
            let path = link.url.path.lowercased()
            if ["/product", "/products/", "/dp/", "/item/", "/catalog/", "/p/", "/shop/", "/listing/", "/prd/"].contains(where: { path.contains($0) }) {
                return .wishlist
            }
            return .ideas
        }
    }

    static let shopHosts: [String] = [
        "amazon", "zara.com", "hm.com", "zalando", "asos.com", "ikea.com", "etsy.com", "aboutyou", "apple.com",
        "wildberries.ru", "ozon.ru", "lamoda.ru", "aliexpress", "ebay", "nike.com", "adidas", "mango.com",
        "uniqlo.com", "massimodutti.com", "bershka.com", "pullandbear.com", "stradivarius.com", "sephora",
        "douglas", "goldapple.ru", "letu.ru", "220.lv", "1a.lv", "rdveikals.lv", "pigu.lt", "kaup24.ee",
        "farfetch.com", "net-a-porter.com", "cos.com", "arket.com", "stories.com", "pandora.net", "swarovski.com",
        "temu.com", "shein.com",
    ]
}
