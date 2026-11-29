import Foundation
import SwiftSoup

/// Everything in one HTML page that can describe its content, gathered in a single parse.
public struct PageSnapshot {
    public var url: URL
    /// `<meta property|name|itemprop>` → content, keys lowercased, first occurrence wins.
    public var meta: [String: String] = [:]
    /// All values of repeated meta keys (several `og:image`, `article:tag`, `video:tag`).
    public var metaAll: [String: [String]] = [:]
    public var title: String?
    public var canonical: URL?
    public var h1: String?
    public var lang: String?
    /// Parsed `application/ld+json` blocks.
    public var jsonLD: [Any] = []
    /// Bodies of data scripts some sites embed (TikTok rehydration, Next.js data, Shopify product JSON).
    public var dataScripts: [String: String] = [:]
    /// schema.org microdata items (`itemscope`), with their direct properties.
    public var microdata: [MicrodataItem] = []
    /// RDFa `property` values outside `<meta>` (schema:price, og:… on other elements).
    public var rdfa: [String: String] = [:]
    /// Large content images in document order (src, data-src, srcset), already absolute.
    public var images: [URL] = []
    public var isShopify = false
    /// Raw text of the page (bounded) for platform adapters that read inline JSON.
    public var html: String

    public init(url: URL, html: String) { self.url = url; self.html = html }

    public func first(_ keys: String...) -> String? {
        for k in keys {
            if let v = meta[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        return nil
    }

    /// Resolves an href/src found in the page: relative and protocol-relative links become absolute.
    public func resolve(_ raw: String?) -> URL? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("data:") || s.hasPrefix("javascript:") { return nil }
        s = HTMLMetaParser.decodeEntities(s)
        if s.hasPrefix("//") { s = "https:" + s }
        if let u = URL(string: s), u.scheme != nil { return u }
        if let enc = s.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed.union(.urlPathAllowed)),
           let u = URL(string: enc, relativeTo: url)?.absoluteURL { return u }
        return URL(string: s, relativeTo: url)?.absoluteURL
    }

    var hasContentMetadata: Bool {
        meta["og:title"] != nil || meta["og:image"] != nil || meta["twitter:title"] != nil || !jsonLD.isEmpty || !microdata.isEmpty
            || !dataScripts.isEmpty
    }
}

public struct MicrodataItem {
    public var types: [String]
    public var properties: [String: [String]]
    public var children: [(prop: String, item: MicrodataItem)]

    public func value(_ key: String) -> String? { properties[key]?.first(where: { !$0.isEmpty }) }
    public func items(_ key: String) -> [MicrodataItem] { children.filter { $0.prop == key }.map { $0.item } }
    public func isType(_ name: String) -> Bool { types.contains { $0.hasSuffix("/" + name) || $0 == name } }
}

public enum PageParser {

    /// Parses with SwiftSoup; a page SwiftSoup cannot handle still yields its meta tags through the regex parser.
    public static func parse(html: String, url: URL) -> PageSnapshot {
        var page = PageSnapshot(url: url, html: html)
        do {
            let doc = try SwiftSoup.parse(html, url.absoluteString)
            try collect(doc, into: &page)
        } catch {
            let fallback = HTMLMetaParser.parse(html)
            page.meta = fallback.meta
            page.title = fallback.title
            page.canonical = page.resolve(fallback.canonical)
            for block in fallback.jsonLD { if let obj = parseJSON(block) { page.jsonLD.append(obj) } }
            page.dataScripts = fallback.dataScripts
        }
        page.isShopify = html.contains("cdn.shopify.com") || html.contains("Shopify.shop") || html.contains("shopify-digital-wallet")
        return page
    }

    static func parseJSON(_ text: String) -> Any? {
        var body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("<!--") { body = String(body.dropFirst(4)) }
        if body.hasSuffix("-->") { body = String(body.dropLast(3)) }
        body = body.replacingOccurrences(of: "<![CDATA[", with: "").replacingOccurrences(of: "]]>", with: "")
        if let obj = try? JSONSerialization.jsonObject(with: Data(body.utf8), options: [.fragmentsAllowed]) { return obj }
        // Some shops leave raw newlines or tabs inside JSON strings.
        let repaired = body.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\t", with: " ")
        return try? JSONSerialization.jsonObject(with: Data(repaired.utf8), options: [.fragmentsAllowed])
    }

    private static func collect(_ doc: Document, into page: inout PageSnapshot) throws {
        page.lang = try doc.select("html").first()?.attr("lang").nilIfEmpty

        for el in try doc.select("meta[content]") {
            let content = HTMLMetaParser.decodeEntities(try el.attr("content"))
            for keyAttr in ["property", "name", "itemprop"] {
                let raw = try el.attr(keyAttr)
                guard !raw.isEmpty else { continue }
                // RDFa allows several space-separated properties on one tag.
                for key in raw.lowercased().split(separator: " ").map(String.init) {
                    if page.meta[key] == nil { page.meta[key] = content }
                    page.metaAll[key, default: []].append(content)
                }
            }
        }

        if let t = try doc.select("title").first()?.text(), !t.isEmpty { page.title = t }
        if let href = try doc.select("link[rel=canonical]").first()?.attr("href") { page.canonical = page.resolve(href) }
        if let h1 = try doc.select("h1").first()?.text(), !h1.isEmpty { page.h1 = String(h1.prefix(300)) }

        for script in try doc.select("script") {
            let type = try script.attr("type").lowercased()
            let id = script.id()
            if type == "application/ld+json" {
                if let obj = parseJSON(script.data()) { page.jsonLD.append(obj) }
            } else if !id.isEmpty, ["__UNIVERSAL_DATA_FOR_REHYDRATION__", "SIGI_STATE", "__NEXT_DATA__", "ProductJson-product-template", "web-pixels-manager-setup"].contains(id) {
                page.dataScripts[id] = script.data()
            } else if type == "application/json", id.lowercased().contains("product") {
                page.dataScripts[id] = script.data()
            }
        }

        // Microdata: top-level itemscopes only; nested ones become children of their parent item.
        for el in try doc.select("[itemscope]") where !hasItemscopeAncestor(el) {
            page.microdata.append(try microItem(el, page: page))
        }

        // RDFa on regular elements (meta tags were handled above).
        for el in try doc.select("[property]") where el.tagNameNormal() != "meta" {
            let key = try el.attr("property").lowercased()
            guard page.rdfa[key] == nil else { continue }
            let content = try el.attr("content")
            let value = content.isEmpty ? try el.text() : content
            if !value.isEmpty { page.rdfa[key] = value }
        }

        // Content images: skip icons, logos, sprites and tracking pixels.
        var seen = Set<String>()
        for img in try doc.select("img").array().prefix(80) {
            var candidates: [String] = []
            for attr in ["data-old-hires", "data-zoom-image", "data-src", "data-lazy-src", "data-original", "src"] {
                let v = try img.attr(attr)
                if !v.isEmpty { candidates.append(v) }
            }
            let srcset = try img.attr("srcset").isEmpty ? try img.attr("data-srcset") : try img.attr("srcset")
            if let best = largestFromSrcset(srcset) { candidates.insert(best, at: 0) }
            guard let raw = candidates.first, let u = page.resolve(raw) else { continue }
            let s = u.absoluteString.lowercased()
            if s.contains("logo") || s.contains("icon") || s.contains("sprite") || s.contains("pixel") || s.hasSuffix(".svg")
                || s.contains("placeholder") || s.contains("blank.") || s.contains("avatar") { continue }
            let w = Int(try img.attr("width")) ?? 0, h = Int(try img.attr("height")) ?? 0
            if (w > 0 && w < 120) || (h > 0 && h < 120) { continue }
            if seen.insert(u.absoluteString).inserted { page.images.append(u) }
        }
    }

    private static func hasItemscopeAncestor(_ el: Element) -> Bool {
        var p = el.parent()
        while let node = p {
            if node.hasAttr("itemscope") { return true }
            p = node.parent()
        }
        return false
    }

    private static func microItem(_ root: Element, page: PageSnapshot) throws -> MicrodataItem {
        let types = try root.attr("itemtype").split(separator: " ").map(String.init)
        var item = MicrodataItem(types: types, properties: [:], children: [])
        try walk(root, isRoot: true, into: &item, page: page)
        return item
    }

    /// Visits descendants of an item, stopping at nested itemscopes (they belong to the child item).
    private static func walk(_ el: Element, isRoot: Bool, into item: inout MicrodataItem, page: PageSnapshot) throws {
        for child in el.children() {
            let props = try child.attr("itemprop").split(separator: " ").map(String.init)
            if child.hasAttr("itemscope") {
                let sub = try microItem(child, page: page)
                for p in props { item.children.append((p, sub)) }
                continue
            }
            for p in props {
                item.properties[p, default: []].append(try microValue(child, page: page))
            }
            try walk(child, isRoot: false, into: &item, page: page)
        }
    }

    private static func microValue(_ el: Element, page: PageSnapshot) throws -> String {
        let content = try el.attr("content")
        if !content.isEmpty { return HTMLMetaParser.decodeEntities(content) }
        switch el.tagNameNormal() {
        case "img", "audio", "video", "source", "embed", "iframe":
            return page.resolve(try el.attr("src"))?.absoluteString ?? ""
        case "a", "link", "area":
            return page.resolve(try el.attr("href"))?.absoluteString ?? ""
        case "data", "meter":
            return try el.attr("value")
        case "time":
            let dt = try el.attr("datetime")
            return dt.isEmpty ? try el.text() : dt
        default:
            return try el.text()
        }
    }

    static func largestFromSrcset(_ srcset: String) -> String? {
        guard !srcset.isEmpty else { return nil }
        var best: (String, Double)?
        for part in srcset.split(separator: ",") {
            let bits = part.trimmingCharacters(in: .whitespaces).split(separator: " ")
            guard let u = bits.first else { continue }
            var size = 1.0
            if bits.count > 1 { size = Double(bits[1].dropLast()) ?? 1 }
            if best == nil || size > best!.1 { best = (String(u), size) }
        }
        return best?.0
    }
}

extension String {
    var nilIfEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
