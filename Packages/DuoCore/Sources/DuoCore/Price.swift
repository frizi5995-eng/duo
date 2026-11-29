import Foundation

/// A price as the shop states it. Exactly one of `amount` (a definite price) or `low`/`high` (a range, when the page
/// does not say which variant is meant) is set. Nothing is guessed: no price is better than a wrong one.
public struct PriceInfo: Codable, Equatable, Sendable {
    public var amount: Double?
    public var low: Double?
    public var high: Double?
    /// The price before a discount, only when the shop marks it as such (strikethrough / list price).
    public var regular: Double?
    /// ISO 4217 code when known ("EUR"), otherwise the symbol the page used.
    public var currency: String?

    public init(amount: Double? = nil, low: Double? = nil, high: Double? = nil, regular: Double? = nil, currency: String? = nil) {
        self.amount = amount; self.low = low; self.high = high; self.regular = regular; self.currency = currency
    }

    public var isRange: Bool { amount == nil && low != nil && high != nil && low != high }
    public var isValid: Bool { amount != nil || low != nil }

    /// "129,99 €", "53,46–73,01 £".
    public var displayText: String? {
        if let amount { return PriceText.format(value: amount, currency: currency) }
        if let low, let high, low != high {
            return PriceText.format(value: low, currency: nil) + "–" + PriceText.format(value: high, currency: currency)
        }
        if let low { return PriceText.format(value: low, currency: currency) }
        return nil
    }

    /// Regular price text, only when it is really higher than the current one.
    public var regularText: String? {
        guard let regular, let amount, regular > amount * 1.001 else { return nil }
        return PriceText.format(value: regular, currency: currency)
    }

    var normalized: PriceInfo {
        var p = self
        if let l = p.low, let h = p.high, l > h { p.low = h; p.high = l }
        if p.amount == nil, let l = p.low, let h = p.high, l == h { p.amount = l; p.low = nil; p.high = nil }
        if p.amount == nil, p.low != nil, p.high == nil { p.amount = p.low; p.low = nil }
        if let r = p.regular, let a = p.amount, r <= a { p.regular = nil }
        if p.amount != nil { p.low = nil; p.high = nil }
        return p
    }
}

public enum PriceText {
    static let symbols: [String: String] = [
        "EUR": "€", "USD": "$", "GBP": "£", "RUB": "₽", "RUR": "₽", "UAH": "₴", "PLN": "zł", "KZT": "₸",
        "CHF": "CHF", "SEK": "kr", "NOK": "kr", "DKK": "kr", "CZK": "Kč", "TRY": "₺", "JPY": "¥", "CNY": "¥",
        "BYN": "Br", "GEL": "₾", "AED": "AED", "ILS": "₪", "HUF": "Ft", "RON": "lei", "BGN": "лв", "CAD": "CA$", "AUD": "A$",
    ]
    static let symbolToCode: [String: String] = [
        "€": "EUR", "$": "USD", "£": "GBP", "₽": "RUB", "₴": "UAH", "zł": "PLN", "₸": "KZT", "kč": "CZK", "₺": "TRY",
        "¥": "JPY", "₾": "GEL", "₪": "ILS", "ft": "HUF", "lei": "RON", "eur": "EUR", "usd": "USD", "gbp": "GBP", "руб": "RUB",
        "руб.": "RUB", "р.": "RUB", "chf": "CHF", "sek": "SEK", "nok": "NOK", "dkk": "DKK", "pln": "PLN", "eiro": "EUR",
    ]

    /// "129.990" + "EUR" → "129,99 €".  "1299" + "RUB" → "1 299 ₽".  Unknown input is passed through untouched.
    public static func format(amount raw: String, currency: String?) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Words around the number ("от 500", "from 20") are the shop's own wording: keep it.
        guard !trimmed.contains(where: \.isLetter), let value = PriceParser.machine(trimmed) else {
            let unit = currency.map { symbols[$0.uppercased()] ?? $0.uppercased() }
            return [trimmed, unit].compactMap { $0 }.joined(separator: " ")
        }
        return format(value: value, currency: currency)
    }

    public static func format(value: Double, currency: String?) -> String {
        let unit = currency.map { symbols[$0.uppercased()] ?? $0 }
        let cents = Int((value * 100).rounded())
        let whole = cents / 100
        let frac = abs(cents % 100)
        var digits = String(abs(whole))
        var grouped = ""
        while digits.count > 3 {
            grouped = "\u{00A0}" + String(digits.suffix(3)) + grouped
            digits = String(digits.dropLast(3))
        }
        grouped = digits + grouped
        var number = (whole < 0 ? "-" : "") + grouped
        if frac != 0 { number += "," + (frac < 10 ? "0\(frac)" : "\(frac)") }
        return [number, unit].compactMap { $0 }.joined(separator: "\u{00A0}")
    }
}

/// Turns the many ways shops write prices into numbers. Ideas follow scrapinghub/price-parser (BSD-3), reimplemented.
public enum PriceParser {

    /// Accepts "129.99", "129,99", "1 299,00", "1,299.00", "1.299,50", "129.-", "€ 49", "49,90 €".
    public static func number(_ raw: String) -> Double? {
        var t = raw.replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "'", with: "")
        t = t.replacingOccurrences(of: ",-", with: "").replacingOccurrences(of: ".-", with: "").replacingOccurrences(of: ",–", with: "")
        let allowed = CharacterSet(charactersIn: "0123456789.,-")
        t = String(t.unicodeScalars.filter { allowed.contains($0) })
        guard t.contains(where: { $0.isNumber }) else { return nil }
        if t.hasPrefix("-") && t.count > 1 && t.dropFirst().contains("-") { return nil }
        let lastDot = t.lastIndex(of: "."), lastComma = t.lastIndex(of: ",")
        if let d = lastDot, let c = lastComma {
            if d > c { t = t.replacingOccurrences(of: ",", with: "") }
            else { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
        } else if lastComma != nil {
            let parts = t.components(separatedBy: ",")
            if parts.count > 2 { t = parts.joined() }
            else if parts.count == 2 && parts[1].count == 3 && !parts[0].isEmpty && parts[0].count <= 3 && parts[0] != "0" { t = parts.joined() }
            else { t = t.replacingOccurrences(of: ",", with: ".") }
        } else if lastDot != nil {
            let parts = t.components(separatedBy: ".")
            if parts.count > 2 { t = parts.joined() }
            else if parts.count == 2 && parts[1].count == 3 && parts[0].count <= 3 && parts[0] != "0" && !raw.contains("$") && !raw.lowercased().contains("usd") && !raw.contains("£") {
                // "1.299" in European notation is a thousand; "$1.299" would be unusual either way.
                t = parts.joined()
            }
        }
        guard let v = Double(t), v.isFinite else { return nil }
        return v
    }

    /// A value from structured data (schema.org, meta tags): "129.990" is 129.99 there, never 129 990.
    /// Anything that is not a plain machine number goes through the human-text parser.
    public static func machine(_ raw: String) -> Double? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.range(of: "^-?[0-9]+(\\.[0-9]+)?$", options: .regularExpression) != nil, let v = Double(t), v.isFinite { return v }
        return number(t)
    }

    /// Currency written next to a price ("€", "EUR", "руб.") → ISO code.
    public static func currency(in text: String) -> String? {
        let lower = text.lowercased()
        for (symbol, code) in PriceText.symbolToCode.sorted(by: { $0.key.count > $1.key.count }) where lower.contains(symbol) {
            return code
        }
        if let m = LinkClassifier.firstMatch("\\b([A-Z]{3})\\b", in: text, group: 1), PriceText.symbols[m] != nil { return m }
        return nil
    }

    /// Amount from any JSON value ("49.90", 49.9, "49,90 €").
    static func amount(_ value: Any?) -> Double? {
        if let n = value as? NSNumber, !(value is Bool) { return plausible(n.doubleValue) }
        if let s = value as? String { return machine(s).flatMap(plausible) }
        return nil
    }

    static func plausible(_ v: Double) -> Double? {
        (v > 0 && v < 10_000_000) ? v : nil
    }
}

/// Chooses the right price out of schema.org offers without mixing up:
/// - the old price and the current one (StrikethroughPrice / ListPrice / MSRP → `regular`),
/// - shipping cost (`shippingDetails`, never read),
/// - monthly payments (specifications with billing duration/increment are skipped),
/// - unit prices ("per 100 ml", `referenceQuantity`) and the prices of other variants,
/// - the low end of a range and an exact price.
public enum OfferSelector {

    public struct Offer {
        var amount: Double?
        var low: Double?
        var high: Double?
        var regular: Double?
        var currency: String?
        var url: String?
        var sku: String?
        var inStock: Bool?
        var count: Int?
    }

    /// Reads one schema.org offer dictionary (Offer or AggregateOffer).
    static func read(_ dict: [String: Any]) -> [Offer] {
        let types = JSONLD.types(of: dict)
        if types.contains("AggregateOffer") {
            var agg = Offer(amount: nil, low: PriceParser.amount(dict["lowPrice"]), high: PriceParser.amount(dict["highPrice"]),
                            regular: nil, currency: dict["priceCurrency"] as? String, url: dict["url"] as? String,
                            sku: nil, inStock: availability(dict["availability"]), count: (dict["offerCount"] as? NSNumber)?.intValue)
            if agg.low == nil, let p = PriceParser.amount(dict["price"]) { agg.low = p }
            if let inner = dict["offers"] {
                let nested = JSONLD.list(inner).compactMap { $0 as? [String: Any] }.flatMap(read)
                if !nested.isEmpty { return nested.map { o in var o = o; if o.currency == nil { o.currency = agg.currency }; return o } }
            }
            return [agg]
        }
        var offer = Offer()
        offer.currency = dict["priceCurrency"] as? String
        offer.url = dict["url"] as? String
        offer.sku = (dict["sku"] as? String) ?? (dict["gtin13"] as? String) ?? (dict["gtin"] as? String)
        offer.inStock = availability(dict["availability"])
        offer.amount = PriceParser.amount(dict["price"])

        for spec in JSONLD.list(dict["priceSpecification"]).compactMap({ $0 as? [String: Any] }) {
            if isInstallment(spec) || isUnitPrice(spec) { continue }
            guard let value = PriceParser.amount(spec["price"]) ?? PriceParser.amount(spec["minPrice"]) else { continue }
            if offer.currency == nil { offer.currency = spec["priceCurrency"] as? String }
            let kind = ((spec["priceType"] as? String) ?? "").lowercased()
            if kind.contains("strikethrough") || kind.contains("listprice") || kind.contains("msrp") || kind.contains("srp") || kind.contains("invoice") {
                offer.regular = value
            } else if kind.contains("saleprice") {
                offer.amount = value
            } else if offer.amount == nil {
                offer.amount = value
            }
        }
        if offer.amount == nil, let p = PriceParser.amount(dict["lowPrice"]) {
            offer.low = p; offer.high = PriceParser.amount(dict["highPrice"])
        }
        return (offer.amount != nil || offer.low != nil) ? [offer] : []
    }

    static func isInstallment(_ spec: [String: Any]) -> Bool {
        if spec["billingDuration"] != nil || spec["billingIncrement"] != nil || spec["billingStart"] != nil { return true }
        let text = ((spec["name"] as? String) ?? "") + " " + ((spec["description"] as? String) ?? "")
        return LinkClassifier.firstMatch("(?i)month|monat|mēnes|месяц|mese|installment|rate\\b|instalment|kredīt|рассрочк", in: text) != nil
    }

    static func isUnitPrice(_ spec: [String: Any]) -> Bool {
        if let ref = spec["referenceQuantity"] as? [String: Any] {
            let value = (ref["value"] as? NSNumber)?.doubleValue ?? Double((ref["value"] as? String) ?? "") ?? 1
            return value != 1 || ref["unitCode"] != nil || ref["unitText"] != nil
        }
        return spec["unitCode"] != nil && spec["priceType"] == nil
    }

    static func availability(_ value: Any?) -> Bool? {
        guard let s = (value as? String)?.lowercased() else { return nil }
        if s.contains("outofstock") || s.contains("soldout") || s.contains("discontinued") { return false }
        if s.contains("instock") || s.contains("limitedavailability") || s.contains("onlineonly") || s.contains("preorder") { return true }
        return nil
    }

    /// Picks the price the page is about. `pageURLs` are the final URL and the canonical URL.
    static func choose(_ offers: [Offer], pageURLs: [URL]) -> PriceInfo? {
        let valid = offers.filter { $0.amount != nil || $0.low != nil }
        guard !valid.isEmpty else { return nil }
        if valid.count == 1 { return info(valid[0]) }

        // 1. The offer whose own URL (or SKU) points at this page / selected variant.
        // Only decisive when exactly one offer (or several with the same price) points here.
        func decisive(_ hits: [Offer]) -> Offer? {
            guard let first = hits.first else { return nil }
            return hits.allSatisfy({ abs(($0.amount ?? $0.low ?? 0) - (first.amount ?? first.low ?? 0)) < 0.005 }) ? first : nil
        }
        for page in pageURLs {
            let pageKey = urlKey(page.absoluteString, relativeTo: page)
            if let hit = decisive(valid.filter { o in o.url.map { urlKey($0, relativeTo: page) == pageKey } ?? false }) { return info(hit) }
            let query = page.query?.lowercased() ?? ""
            if !query.isEmpty, let hit = decisive(valid.filter { o in o.sku.map { query.contains($0.lowercased()) } ?? false }) { return info(hit) }
        }
        // 2. All offers cost the same → that price, whatever the variant.
        let amounts = valid.compactMap { $0.amount }
        let currency = valid.compactMap { $0.currency }.first
        if amounts.count == valid.count, let first = amounts.first, amounts.allSatisfy({ abs($0 - first) < 0.005 }) {
            let regulars = valid.compactMap { $0.regular }
            return PriceInfo(amount: first, regular: regulars.count == valid.count ? regulars.first : nil, currency: currency).normalized
        }
        // 3. Different prices and no way to tell which one is selected → an honest range.
        let lows = valid.compactMap { $0.amount ?? $0.low }
        let highs = valid.compactMap { $0.amount ?? $0.high ?? $0.low }
        guard let lo = lows.min(), let hi = highs.max() else { return nil }
        return PriceInfo(low: lo, high: hi, currency: currency).normalized
    }

    static func info(_ o: Offer) -> PriceInfo {
        if let a = o.amount { return PriceInfo(amount: a, regular: o.regular, currency: o.currency).normalized }
        if let c = o.count, c == 1, let l = o.low { return PriceInfo(amount: l, currency: o.currency).normalized }
        return PriceInfo(low: o.low, high: o.high ?? o.low, currency: o.currency).normalized
    }

    /// Path + variant-identifying query of a URL, for matching offers to the page.
    static func urlKey(_ raw: String, relativeTo base: URL) -> String {
        guard let u = URL(string: raw, relativeTo: base)?.absoluteURL else { return raw }
        let clean = LinkClassifier.cleaned(u)
        var path = clean.path.lowercased()
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        let query = (URLComponents(url: clean, resolvingAgainstBaseURL: false)?.queryItems ?? [])
            .filter { ["variant", "sku", "size", "color", "colour", "v", "option", "pid", "id"].contains($0.name.lowercased()) }
            .sorted { $0.name < $1.name }.map { "\($0.name)=\($0.value ?? "")" }.joined(separator: "&")
        return LinkClassifier.normalizedHost(clean.host ?? "") + path + (query.isEmpty ? "" : "?" + query)
    }
}
