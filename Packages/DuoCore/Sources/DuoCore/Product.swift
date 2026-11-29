import Foundation

public enum Availability: String, Codable, Sendable {
    case inStock, outOfStock, preorder, unknown
}

/// What a shop page says about the product, beyond the name and the picture.
public struct ProductDetails: Codable, Equatable, Sendable {
    public var name: String?
    public var brand: String?
    public var model: String?
    public var sku: String?
    public var color: String?
    public var size: String?
    public var availability: Availability = .unknown
    public var price: PriceInfo?
    public var images: [URL] = []

    public init() {}

    var isEmpty: Bool { name == nil && price == nil && images.isEmpty && brand == nil }

    mutating func fillMissing(from o: ProductDetails) {
        if name == nil { name = o.name }
        if brand == nil { brand = o.brand }
        if model == nil { model = o.model }
        if sku == nil { sku = o.sku }
        if color == nil { color = o.color }
        if size == nil { size = o.size }
        if availability == .unknown { availability = o.availability }
        if price == nil || price?.isValid == false { price = o.price }
        else if var p = price, p.currency == nil, let c = o.price?.currency { p.currency = c; price = p }
        for img in o.images where !images.contains(img) && images.count < 6 { images.append(img) }
    }
}

/// Small helpers for schema.org JSON-LD trees.
enum JSONLD {
    static func list(_ value: Any?) -> [Any] {
        if let a = value as? [Any] { return a }
        if let v = value { return [v] }
        return []
    }

    static func types(of dict: [String: Any]) -> [String] {
        let raw = list(dict["@type"]).compactMap { $0 as? String }
        return raw.map { t in t.components(separatedBy: "/").last.map { $0.components(separatedBy: ":").last ?? $0 } ?? t }
    }

    /// Every dictionary in the tree (graph, nested entities, arrays), depth-limited.
    static func allObjects(_ roots: [Any]) -> [[String: Any]] {
        var out: [[String: Any]] = []
        func visit(_ node: Any, _ depth: Int) {
            guard depth < 10, out.count < 2000 else { return }
            if let arr = node as? [Any] { arr.forEach { visit($0, depth + 1) } }
            else if let d = node as? [String: Any] {
                out.append(d)
                for (k, v) in d where k != "review" && k != "reviews" && k != "aggregateRating" { visit(v, depth + 1) }
            }
        }
        roots.forEach { visit($0, 0) }
        return out
    }

    static func string(_ value: Any?) -> String? {
        if let s = value as? String { return HTMLMetaParser.decodeEntities(s).nilIfEmpty }
        if let d = value as? [String: Any] { return string(d["name"] ?? d["@value"] ?? d["text"]) }
        if let a = value as? [Any] { return a.lazy.compactMap { string($0) }.first }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }

    static func images(_ value: Any?, page: PageSnapshot) -> [URL] {
        var out: [URL] = []
        for v in list(value) {
            if let s = v as? String, let u = page.resolve(s) { out.append(u) }
            else if let d = v as? [String: Any], let u = page.resolve((d["contentUrl"] as? String) ?? (d["url"] as? String)) { out.append(u) }
        }
        return out
    }
}

enum ProductExtractor {

    /// Product data from every structured source on the page, best source first:
    /// JSON-LD → microdata → Open Graph product tags → RDFa.
    static func extract(_ page: PageSnapshot) -> ProductDetails? {
        var result = fromJSONLD(page) ?? ProductDetails()
        if let m = fromMicrodata(page) { result.fillMissing(from: m) }
        result.fillMissing(from: fromMeta(page))
        result.fillMissing(from: fromRDFa(page))
        if result.price?.currency == nil, var p = result.price {
            p.currency = page.first("product:price:currency", "og:price:currency", "pricecurrency")
            result.price = p
        }
        return result.isEmpty ? nil : result
    }

    // MARK: JSON-LD

    static func fromJSONLD(_ page: PageSnapshot) -> ProductDetails? {
        let objects = JSONLD.allObjects(page.jsonLD)
        let groups = objects.filter { JSONLD.types(of: $0).contains("ProductGroup") }
        var products = objects.filter { let t = JSONLD.types(of: $0); return t.contains("Product") || t.contains("IndividualProduct") || t.contains("ProductModel") }
        // Several Products that share a name or a group are variants (sizes, colours) of one item.
        guard !products.isEmpty || !groups.isEmpty else { return nil }
        if let group = groups.first {
            let variants = JSONLD.list(group["hasVariant"]).compactMap { $0 as? [String: Any] }
            if !variants.isEmpty { products = variants }
        } else if products.count > 1 {
            // Without a ProductGroup, only products named like the first one are variants of it; the rest are
            // "related products" and must not influence the price.
            let firstName = JSONLD.string(products[0]["name"])?.lowercased()
            products = products.filter { JSONLD.string($0["name"])?.lowercased() == firstName }
        }
        let main = groups.first ?? products.first!
        var d = ProductDetails()
        d.name = JSONLD.string(main["name"]) ?? products.lazy.compactMap { JSONLD.string($0["name"]) }.first
        d.brand = JSONLD.string(main["brand"]) ?? products.lazy.compactMap { JSONLD.string($0["brand"]) }.first
            ?? JSONLD.string(main["manufacturer"])
        d.model = JSONLD.string(main["model"])
        d.images = JSONLD.images(main["image"], page: page) + products.prefix(3).flatMap { JSONLD.images($0["image"], page: page) }
        d.images = Array(NSOrderedSet(array: d.images).compactMap { $0 as? URL }.prefix(6))

        var pageURLs = [page.url]
        if let c = page.canonical { pageURLs.append(c) }

        // Variant selection: the variant whose URL / SKU matches the page, or the only one.
        var selected: [String: Any]?
        if products.count > 1 {
            for u in pageURLs {
                let key = OfferSelector.urlKey(u.absoluteString, relativeTo: u)
                // The variant's own URL, or (Shopify, many shops) the URL of its offer.
                selected = products.first { p in
                    var raws = [(p["url"] as? String), (p["@id"] as? String)].compactMap { $0 }
                    raws += JSONLD.list(p["offers"]).compactMap { ($0 as? [String: Any])?["url"] as? String }
                    return raws.contains { OfferSelector.urlKey($0, relativeTo: u) == key }
                }
                if selected != nil { break }
                if let q = u.query?.lowercased(), !q.isEmpty {
                    selected = products.first { p in (p["sku"] as? String).map { q.contains($0.lowercased()) } ?? false }
                    if selected != nil { break }
                }
            }
        } else {
            selected = products.first
        }
        if let s = selected {
            d.sku = JSONLD.string(s["sku"])
            d.color = JSONLD.string(s["color"])
            d.size = JSONLD.string(s["size"])
            if let raw = (s["url"] as? String) ?? (s["@id"] as? String), let u = page.resolve(raw) { pageURLs.append(u) }
        }

        let source = selected.map { [$0] } ?? products
        var offers: [OfferSelector.Offer] = []
        for p in source { offers += JSONLD.list(p["offers"]).compactMap { $0 as? [String: Any] }.flatMap(OfferSelector.read) }
        if offers.isEmpty, let g = groups.first {
            offers = JSONLD.list(g["offers"]).compactMap { $0 as? [String: Any] }.flatMap(OfferSelector.read)
        }
        d.price = OfferSelector.choose(offers, pageURLs: pageURLs)
        let stock = offers.compactMap { $0.inStock }
        if !stock.isEmpty { d.availability = stock.contains(true) ? .inStock : .outOfStock }
        return d
    }

    // MARK: Microdata

    static func fromMicrodata(_ page: PageSnapshot) -> ProductDetails? {
        func allItems(_ items: [MicrodataItem]) -> [MicrodataItem] { items.flatMap { [$0] + allItems($0.children.map { $0.item }) } }
        guard let product = allItems(page.microdata).first(where: { $0.isType("Product") }) else { return nil }
        var d = ProductDetails()
        d.name = product.value("name").map(HTMLMetaParser.decodeEntities)
        d.brand = product.value("brand") ?? product.items("brand").first?.value("name")
        d.sku = product.value("sku")
        d.color = product.value("color")
        d.model = product.value("model")
        d.images = (product.properties["image"] ?? []).compactMap { page.resolve($0) }
        var offers: [OfferSelector.Offer] = []
        for item in product.items("offers") {
            var o = OfferSelector.Offer()
            o.currency = item.value("priceCurrency")
            o.amount = item.value("price").flatMap { PriceParser.machine($0) }.flatMap(PriceParser.plausible)
            o.low = item.value("lowPrice").flatMap { PriceParser.machine($0) }
            o.high = item.value("highPrice").flatMap { PriceParser.machine($0) }
            o.url = item.value("url")
            o.inStock = OfferSelector.availability(item.value("availability"))
            if o.currency == nil, let raw = item.value("price") { o.currency = PriceParser.currency(in: raw) }
            if o.amount != nil || o.low != nil { offers.append(o) }
        }
        if offers.isEmpty, let raw = product.value("price"), let v = PriceParser.machine(raw).flatMap(PriceParser.plausible) {
            offers.append(OfferSelector.Offer(amount: v, currency: product.value("priceCurrency") ?? PriceParser.currency(in: raw)))
        }
        d.price = OfferSelector.choose(offers, pageURLs: [page.url] + (page.canonical.map { [$0] } ?? []))
        let stock = offers.compactMap { $0.inStock }
        if !stock.isEmpty { d.availability = stock.contains(true) ? .inStock : .outOfStock }
        return d
    }

    // MARK: Open Graph / Facebook product tags

    static func fromMeta(_ page: PageSnapshot) -> ProductDetails {
        var d = ProductDetails()
        d.brand = page.first("product:brand", "og:brand", "brand")
        let currency = page.first("product:price:currency", "og:price:currency", "product:sale_price:currency")
        let sale = page.first("product:sale_price:amount").flatMap(PriceParser.machine).flatMap(PriceParser.plausible)
        let main = page.first("product:price:amount", "og:price:amount", "product:price").flatMap(PriceParser.machine).flatMap(PriceParser.plausible)
        let original = page.first("product:original_price:amount", "og:original_price:amount").flatMap(PriceParser.machine).flatMap(PriceParser.plausible)
        if let current = sale ?? main {
            let regular = sale != nil ? (main ?? original) : original
            d.price = PriceInfo(amount: current, regular: regular, currency: currency).normalized
        }
        if let a = page.first("product:availability", "og:availability") {
            d.availability = OfferSelector.availability(a.replacingOccurrences(of: " ", with: "")).map { $0 ? .inStock : .outOfStock } ?? .unknown
        }
        d.color = page.first("product:color")
        d.size = page.first("product:size")
        return d
    }

    // MARK: RDFa

    static func fromRDFa(_ page: PageSnapshot) -> ProductDetails {
        var d = ProductDetails()
        let r = page.rdfa
        if let raw = r["schema:price"] ?? r["price"] ?? r["og:price:amount"], let v = PriceParser.machine(raw).flatMap(PriceParser.plausible) {
            d.price = PriceInfo(amount: v, currency: r["schema:pricecurrency"] ?? r["pricecurrency"] ?? PriceParser.currency(in: raw))
        }
        d.name = r["schema:name"]
        d.brand = r["schema:brand"]
        return d
    }

    // MARK: Shopify

    /// Shopify stores publish the product as JSON next to its page (`/products/<handle>.js`), with exact variant prices.
    static func shopifyJSONURL(for url: URL, page: PageSnapshot) -> URL? {
        guard page.isShopify, url.path.contains("/products/") else { return nil }
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var path = comps.path
        while path.hasSuffix("/") { path.removeLast() }
        guard !path.hasSuffix(".js"), !path.hasSuffix(".json") else { return nil }
        comps.path = path + ".js"
        comps.query = nil; comps.fragment = nil
        return comps.url
    }

    /// Reads Shopify's product JSON. Prices are in minor units; the currency comes from the page.
    static func fromShopifyJSON(_ data: Data, pageURL: URL, currency: String?) -> ProductDetails? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], obj["variants"] != nil else { return nil }
        var d = ProductDetails()
        d.name = JSONLD.string(obj["title"])
        d.brand = JSONLD.string(obj["vendor"])
        let variants = JSONLD.list(obj["variants"]).compactMap { $0 as? [String: Any] }
        let wanted = URLComponents(url: pageURL, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "variant" })?.value
        func cents(_ v: Any?) -> Double? {
            if let n = v as? NSNumber { return PriceParser.plausible(n.doubleValue / 100) }
            if let s = v as? String { return PriceParser.machine(s).map { $0 / 100 }.flatMap(PriceParser.plausible) }
            return nil
        }
        let pick = wanted.flatMap { w in variants.first { String(describing: $0["id"] ?? "") == w } } ?? (variants.count == 1 ? variants.first : nil)
        if let v = pick {
            d.price = PriceInfo(amount: cents(v["price"]), regular: cents(v["compare_at_price"]), currency: currency).normalized
            d.sku = JSONLD.string(v["sku"])
            d.availability = (v["available"] as? Bool).map { $0 ? .inStock : .outOfStock } ?? .unknown
            let title = JSONLD.string(v["title"]) ?? ""
            if title.lowercased() != "default title" { d.size = title }
        } else {
            let prices = variants.compactMap { cents($0["price"]) }
            if let lo = prices.min(), let hi = prices.max() {
                d.price = PriceInfo(low: lo, high: hi, currency: currency).normalized
            }
            d.availability = variants.contains { ($0["available"] as? Bool) == true } ? .inStock : .outOfStock
        }
        if d.price?.currency == nil { d.price = nil }   // never show a number without knowing its currency
        let base = URL(string: "https://\(pageURL.host ?? "")") ?? pageURL
        d.images = JSONLD.list(obj["images"]).compactMap { $0 as? String }.prefix(5).compactMap { s in
            URL(string: s.hasPrefix("//") ? "https:" + s : s, relativeTo: base)?.absoluteURL
        }
        return d
    }

    /// The store currency as Shopify prints it into its pages.
    static func shopifyCurrency(_ page: PageSnapshot) -> String? {
        page.first("og:price:currency", "product:price:currency")
            ?? LinkClassifier.firstMatch("Shopify\\.currency\\s*=\\s*\\{\\s*\"active\"\\s*:\\s*\"([A-Z]{3})\"", in: page.html, group: 1)
            ?? LinkClassifier.firstMatch("\"currencyCode\"\\s*:\\s*\"([A-Z]{3})\"", in: page.html, group: 1)
    }

    // MARK: Amazon

    /// Amazon pages carry no structured data; the visible price block is read directly.
    static func amazon(_ page: PageSnapshot) -> ProductDetails? {
        let host = page.url.host?.lowercased() ?? ""
        guard host.contains("amazon.") || host.hasPrefix("amzn.") else { return nil }
        var d = ProductDetails()
        let html = page.html
        if let raw = LinkClassifier.firstMatch("id=\"apex-pricetopay-accessibility-label\"[^>]*>\\s*([^<]+)<", in: html, group: 1)
            ?? LinkClassifier.firstMatch("class=\"a-price[^\"]*priceToPay[^\"]*\"[^>]*>\\s*<span class=\"a-offscreen\">\\s*([^<]+)<", in: html, group: 1) {
            let currency = PriceParser.currency(in: raw)
            if let v = PriceParser.number(raw).flatMap(PriceParser.plausible), currency != nil {
                var info = PriceInfo(amount: v, currency: currency)
                if let basis = LinkClassifier.firstMatch("class=\"[^\"]*basisPrice[^\"]*\"[\\s\\S]{0,400}?class=\"a-offscreen\">\\s*([^<]+)<", in: html, group: 1) {
                    info.regular = PriceParser.number(basis)
                }
                d.price = info.normalized
            }
        }
        if let t = LinkClassifier.firstMatch("id=\"productTitle\"[^>]*>\\s*([^<]+)<", in: html, group: 1) {
            d.name = HTMLMetaParser.decodeEntities(t).trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let t = page.title {
            var name = t
            for prefix in ["Amazon.de: ", "Amazon.com: ", "Amazon.co.uk: ", "Amazon.it: ", "Amazon.fr: ", "Amazon.es: "] where name.hasPrefix(prefix) {
                name = String(name.dropFirst(prefix.count))
            }
            if let r = name.range(of: " : Amazon", options: .backwards) { name = String(name[..<r.lowerBound]) }
            if let r = name.range(of: " - Amazon", options: .backwards) { name = String(name[..<r.lowerBound]) }
            d.name = name.nilIfEmpty
        }
        if let img = LinkClassifier.firstMatch("data-old-hires=\"(https://[^\"]+)\"", in: html, group: 1)
            ?? LinkClassifier.firstMatch("\"hiRes\":\"(https://[^\"]+)\"", in: html, group: 1)
            ?? LinkClassifier.firstMatch("id=\"(?:landingImage|main-image)\"[^>]*src=\"(https://[^\"]+)\"", in: html, group: 1),
           let u = URL(string: img) {
            d.images = [u]
        }
        if let brand = LinkClassifier.firstMatch("id=\"bylineInfo\"[^>]*>(?:Brand|Marke|Marque|Marca):\\s*([^<]+)<", in: html, group: 1) {
            d.brand = brand.trimmingCharacters(in: .whitespaces)
        }
        return d.isEmpty ? nil : d
    }
}
