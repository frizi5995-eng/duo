import Foundation

/// Turns a shop's long product name into a short card title of 2–4 informative words:
///   "Jean Paul Gaultier Le Beau Eau de Toilette 125 ml — мужская туалетная вода" → "JPG Le Beau"
///   "Pandora Moments Sterling Silver Heart Charm Bracelet"                  → "Браслет Pandora Moments"
/// Words are classified (brand, product type, model, descriptor, size, code) instead of cutting after N words.
/// The full name is always kept separately.
public enum TitleShortener {

    public enum Language: String { case ru, en }

    // MARK: Dictionaries

    /// Long brand names that people really say in short.
    static let brandAbbreviations: [String: String] = [
        "jean paul gaultier": "JPG", "yves saint laurent": "YSL", "saint laurent": "YSL", "dolce & gabbana": "D&G",
        "dolce&gabbana": "D&G", "dolce and gabbana": "D&G", "calvin klein": "CK", "michael kors": "MK",
        "carolina herrera": "Carolina Herrera", "giorgio armani": "Armani", "emporio armani": "Emporio Armani",
        "paco rabanne": "Rabanne", "hugo boss": "Boss", "ralph lauren": "Ralph Lauren", "polo ralph lauren": "Ralph Lauren",
        "tommy hilfiger": "Tommy", "victoria's secret": "VS", "victoria’s secret": "VS", "the north face": "TNF",
        "louis vuitton": "LV", "bang & olufsen": "B&O", "viktor & rolf": "V&R", "viktor&rolf": "V&R", "maison margiela": "Margiela",
        "christian dior": "Dior", "estée lauder": "Estée Lauder", "marc jacobs": "Marc Jacobs", "abercrombie & fitch": "A&F",
        "american eagle": "AE", "massimo dutti": "Massimo Dutti", "pull & bear": "Pull&Bear", "pull&bear": "Pull&Bear",
    ]

    /// Brands recognised in a name when the shop does not state the brand separately.
    static let knownBrands: [String] = [
        "jean paul gaultier", "yves saint laurent", "dolce & gabbana", "calvin klein", "michael kors", "carolina herrera",
        "giorgio armani", "emporio armani", "paco rabanne", "hugo boss", "ralph lauren", "tommy hilfiger", "the north face",
        "louis vuitton", "bang & olufsen", "viktor & rolf", "maison margiela", "marc jacobs", "massimo dutti", "new balance",
        "victoria's secret", "pandora", "swarovski", "chanel", "dior", "gucci", "prada", "versace", "lancôme", "lancome",
        "guerlain", "givenchy", "hermès", "hermes", "burberry", "tom ford", "creed", "montblanc", "valentino", "chloé", "chloe",
        "nike", "adidas", "puma", "reebok", "asics", "converse", "vans", "levi's", "zara", "mango", "uniqlo", "lego",
        "apple", "samsung", "sony", "jbl", "bose", "philips", "tefal", "dyson", "bosch", "xiaomi", "huawei", "lenovo",
        "logitech", "garmin", "ikea", "nespresso", "delonghi", "de'longhi", "kitchenaid", "smeg", "braun", "oral-b",
        "the ordinary", "clinique", "kiehl's", "la roche-posay", "nivea", "loreal", "l'oréal", "mac", "nars", "rituals",
        "stanley", "fjällräven", "fjallraven", "patagonia", "ray-ban", "casio", "seiko", "fossil", "daniel wellington",
    ]

    /// Product types: key phrases in RU / EN / LV / IT / DE / FR → display noun.
    static let productTypes: [(keys: [String], ru: String, en: String)] = [
        (["eau de toilette", "edt", "туалетная вода", "tualetes ūdens", "tualetes udens", "eau de toilette pour homme"], "Туалетная вода", "Eau de toilette"),
        (["eau de parfum", "edp", "парфюмерная вода", "parfimērijas ūdens", "parfimerijas udens"], "Парфюм", "Eau de parfum"),
        (["perfume", "духи", "smaržas", "profumo", "parfüm"], "Парфюм", "Perfume"),
        (["bracelet", "браслет", "rokassprādze", "aproce", "bracciale", "armband"], "Браслет", "Bracelet"),
        (["necklace", "ожерелье", "колье", "kaklarota", "collana", "halskette"], "Колье", "Necklace"),
        (["pendant", "кулон", "kulons", "ciondolo", "anhänger"], "Кулон", "Pendant"),
        (["earrings", "серьги", "auskari", "orecchini", "ohrringe"], "Серьги", "Earrings"),
        (["ring", "кольцо", "gredzens", "anello"], "Кольцо", "Ring"),
        (["charm", "шарм", "piekariņš", "talismano"], "Шарм", "Charm"),
        (["watch", "часы", "pulkstenis", "orologio", "uhr"], "Часы", "Watch"),
        (["headphones", "earbuds", "earphones", "наушники", "austiņas", "austinas", "cuffie", "kopfhörer"], "Наушники", "Headphones"),
        (["speaker", "колонка", "skaļrunis", "altoparlante", "lautsprecher"], "Колонка", "Speaker"),
        (["kettle", "чайник", "tējkanna", "tejkanna", "bollitore", "wasserkocher"], "Чайник", "Kettle"),
        (["coffee machine", "кофемашина", "kafijas automāts", "macchina da caffè", "kaffeemaschine"], "Кофемашина", "Coffee machine"),
        (["bookcase", "shelf", "стеллаж", "полка", "grāmatplaukts", "plaukts", "libreria", "regal", "bücherregal"], "Стеллаж", "Shelf"),
        (["lamp", "лампа", "светильник", "lampa", "laelamp", "lampada", "leuchte"], "Лампа", "Lamp"),
        (["rug pad", "rug gripper", "подложка под ковёр", "подложка"], "Подложка", "Rug pad"),
        (["rug", "carpet", "ковёр", "ковер", "paklājs", "tappeto", "teppich"], "Ковёр", "Rug"),
        (["candle", "свеча", "svece", "candela", "kerze"], "Свеча", "Candle"),
        (["bag", "handbag", "сумка", "soma", "borsa", "tasche"], "Сумка", "Bag"),
        (["backpack", "рюкзак", "mugursoma", "zaino", "rucksack"], "Рюкзак", "Backpack"),
        (["wallet", "кошелёк", "кошелек", "maks", "portafoglio", "geldbörse"], "Кошелёк", "Wallet"),
        (["sneakers", "trainers", "кроссовки", "sporta apavi", "sneaker", "turnschuhe"], "Кроссовки", "Sneakers"),
        (["boots", "ботинки", "сапоги", "zābaki", "stivali", "stiefel"], "Ботинки", "Boots"),
        (["t-shirt", "tee", "футболка", "t-krekls", "maglietta"], "Футболка", "T-shirt"),
        (["hoodie", "sweatshirt", "худи", "толстовка", "džemperis", "felpa"], "Худи", "Hoodie"),
        (["jacket", "coat", "куртка", "пальто", "jaka", "giacca", "jacke"], "Куртка", "Jacket"),
        (["dress", "платье", "kleita", "vestito", "kleid"], "Платье", "Dress"),
        (["jeans", "джинсы", "džinsi", "jeans"], "Джинсы", "Jeans"),
        (["scarf", "шарф", "šalle", "sciarpa", "schal"], "Шарф", "Scarf"),
        (["sunglasses", "очки", "saulesbrilles", "occhiali"], "Очки", "Sunglasses"),
        (["camera", "фотоаппарат", "kamera", "fotocamera"], "Фотоаппарат", "Camera"),
        (["projector", "проектор", "projektors", "proiettore"], "Проектор", "Projector"),
        (["book", "книга", "grāmata", "libro", "buch"], "Книга", "Book"),
        (["cream", "крем", "krēms", "crema", "creme"], "Крем", "Cream"),
        (["serum", "сыворотка", "serums", "siero"], "Сыворотка", "Serum"),
        (["lipstick", "помада", "lūpu krāsa", "rossetto"], "Помада", "Lipstick"),
        (["mug", "cup", "кружка", "krūze", "tazza", "tasse"], "Кружка", "Mug"),
        (["phone", "smartphone", "смартфон", "telefons", "telefono"], "Смартфон", "Phone"),
        (["set", "gift set", "набор", "komplekts", "cofanetto"], "Набор", "Set"),
    ]

    /// Words that describe rather than name: materials, colours, audience, marketing, jewellery details.
    static let descriptors: Set<String> = [
        // audience
        "men", "women", "man", "woman", "mens", "womens", "men's", "women's", "for", "him", "her", "unisex", "kids", "homme", "femme",
        "pour", "мужская", "мужской", "мужские", "женская", "женский", "женские", "для", "vīriešu", "sieviešu", "vīriešiem",
        "sievietēm", "uomo", "donna", "herren", "damen", "damen-", "herren-",
        // materials / finishes
        "sterling", "silver", "gold", "rose", "plated", "14k", "18k", "925", "leather", "cotton", "wool", "cashmere", "linen",
        "plastic", "plast", "glass", "steel", "stainless", "ceramic", "wooden", "серебро", "серебряный", "золото", "кожа",
        "sudraba", "zelta", "āda", "argento", "oro", "pelle",
        // jewellery / product details
        "heart", "clasp", "snake", "chain", "pavé", "pave", "sparkling", "engravable", "infinity", "charm-", "moment",
        "wireless", "bluetooth", "noise", "cancelling", "true", "over-ear", "on-ear", "in-ear", "portable", "smart", "electric",
        "sportswear", "originals", "essentials-", "classic", "original",
        // marketing
        "new", "sale", "hot", "bestseller", "best", "seller", "limited", "edition", "exclusive", "official", "free", "shipping",
        "новинка", "хит", "скидка", "jaunums", "atlaide", "nuovo", "neu",
        // colours
        "black", "white", "blue", "red", "green", "grey", "gray", "pink", "beige", "brown", "navy", "yellow", "purple", "orange",
        "чёрный", "черный", "белый", "синий", "красный", "melns", "balts", "zils", "sarkans", "nero", "bianco", "schwarz", "weiß",
        "valge", "baltā", "krāsā",
    ]

    static let stopWords: Set<String> = ["with", "and", "in", "of", "the", "a", "an", "&", "+", "с", "и", "в", "ar", "un", "con", "di", "e", "mit", "und", "–", "-", "—", "|", "/"]

    // MARK: API

    public static func shorten(_ fullTitle: String, brand rawBrand: String? = nil, language: Language = .ru) -> String {
        let cleaned = clean(fullTitle)
        guard !cleaned.isEmpty else { return fullTitle.trimmingCharacters(in: .whitespacesAndNewlines) }

        // Brand: from the shop, otherwise a known brand at the start of the name.
        var brand = rawBrand?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        if let b = brand, b.count > 40 || b.lowercased() == "brand" || b.lowercased().hasPrefix("http") { brand = nil }
        let lower = cleaned.lowercased()
        if brand == nil {
            brand = knownBrands.filter { lower.hasPrefix($0 + " ") || lower == $0 }.max(by: { $0.count < $1.count })
                .map { String(cleaned.prefix($0.count)) }
        }

        // Words after the brand (the brand may also appear later or not at all).
        var rest = cleaned
        if let b = brand {
            if let r = rest.range(of: b, options: [.caseInsensitive, .anchored]) { rest = String(rest[r.upperBound...]) }
            else if let r = rest.range(of: b, options: .caseInsensitive) { rest.removeSubrange(r) }
            else {
                // Spelling differences between the brand field and the name ("DeLonghi" / "De'Longhi"):
                // compare letters only over the first one to three words, and keep the name's own spelling.
                let key = b.lowercased().filter(\.isLetter)
                let words = tokens(rest)
                for n in 1...max(1, min(3, words.count)) where n <= words.count && words.prefix(n).joined().lowercased().filter(\.isLetter) == key {
                    brand = words.prefix(n).joined(separator: " ")
                    rest = words.dropFirst(n).joined(separator: " ")
                    break
                }
            }
        }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—|"))

        // Product type: the head noun of the first clause. English puts it last ("Heart Charm Bracelet" → bracelet),
        // so the last type phrase before " with " / " for " / a comma wins.
        var typeDisplay: String?
        var typeStart: String.Index?
        let restLower = rest.lowercased()
        let clauseEnd = [" with ", " for ", " ar ", " с ", " для ", ",", " - ", " – ", " — ", " | "]
            .compactMap { restLower.range(of: $0)?.lowerBound }.min() ?? restLower.endIndex
        let clause = String(restLower[..<clauseEnd])
        var lastTypeAt: String.Index?
        for entry in productTypes {
            for key in entry.keys {
                guard let r = wordRange(of: key, in: clause) else { continue }
                if lastTypeAt == nil || r.lowerBound > lastTypeAt! {
                    lastTypeAt = r.lowerBound
                    typeDisplay = language == .ru ? entry.ru : entry.en
                }
                if typeStart == nil || r.lowerBound < typeStart! { typeStart = r.lowerBound }
            }
        }
        if typeDisplay == nil {
            // A type mentioned later ("Tastea Kettle, Grey") still names the product.
            for entry in productTypes {
                for key in entry.keys {
                    guard let r = wordRange(of: key, in: restLower) else { continue }
                    if typeStart == nil || r.lowerBound < typeStart! {
                        typeStart = r.lowerBound
                        typeDisplay = language == .ru ? entry.ru : entry.en
                    }
                }
            }
        }

        // Model words: from the start until the first type phrase, separator, size, code or descriptor.
        let zoneEnd = typeStart.map { restLower.distance(from: restLower.startIndex, to: $0) } ?? rest.count
        let modelZone = String(rest.prefix(zoneEnd))
        var model: [String] = []
        for raw in mergedTokens(modelZone) {
            let endsClause = raw.hasSuffix(",") || raw.hasSuffix(";")
            let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: ",.;:()[]\"«»"))
            let lw = w.lowercased()
            if w.isEmpty || ["-", "–", "—", "|", "/", "+"].contains(w) {
                if model.isEmpty { continue } else { break }
            }
            if isSize(w) || isCode(w) || isDescriptor(lw) || stopWords.contains(lw) {
                if model.isEmpty { continue } else { break }
            }
            model.append(w)
            if endsClause || model.count >= 4 { break }
        }
        model = fixCase(model)

        let brandDisplay = brand.map { abbreviation(for: $0) }
        var parts: [String] = []
        let specific = model.count >= 2 || model.contains(where: { $0.contains(where: \.isNumber) })
        if specific {
            parts = [brandDisplay].compactMap { $0 } + model
        } else if let t = typeDisplay, !model.isEmpty {
            parts = [t] + [brandDisplay].compactMap { $0 } + model
        } else if !model.isEmpty {
            parts = [brandDisplay].compactMap { $0 } + model
        } else if let t = typeDisplay {
            parts = [t] + [brandDisplay].compactMap { $0 }
        }
        var result = parts.joined(separator: " ")
        if result.split(separator: " ").count < 2 || result.count < 3 {
            // Nothing recognisable: the first words of the cleaned name, cut at a word boundary.
            result = tokens(cleaned).prefix(4).joined(separator: " ")
        }
        if result.count > 42 {
            let cut = String(result.prefix(42))
            result = cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? cut
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—"))
    }

    static func abbreviation(for brand: String) -> String {
        let key = brand.lowercased()
        if let a = brandAbbreviations[key] { return a }
        // Sub-brand labels ("Nike Sportswear", "adidas Originals") → the brand people know.
        let words = brand.split(separator: " ").map(String.init)
        if words.count > 1 {
            let kept = words.filter { !descriptors.contains($0.lowercased()) && !["performance", "sportswear", "originals", "home", "beauty", "kids"].contains($0.lowercased()) }
            if !kept.isEmpty && kept.count < words.count { return abbreviation(for: kept.joined(separator: " ")) }
        }
        // ALL-CAPS brand names longer than an acronym read better in title case ("JEAN PAUL" → "Jean Paul").
        if brand == brand.uppercased(), brand.count > 4, brand.contains(" ") { return brand.capitalized }
        return brand
    }

    // MARK: Cleaning

    /// Removes the shop name, bracketed codes, trailing translations ("— мужская туалетная вода") and extra spaces.
    static func clean(_ title: String) -> String {
        var t = HTMLMetaParser.decodeEntities(title).replacingOccurrences(of: "\u{00A0}", with: " ")
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        // "Name | Shop", "Name - Shop" with a short last segment.
        for sep in [" | ", " – ", " — ", " - ", " :: ", " · "] {
            let parts = t.components(separatedBy: sep)
            if parts.count >= 2, let last = parts.last, last.split(separator: " ").count <= 3, parts.dropLast().joined(separator: sep).count >= 8 {
                let shopish = last.lowercased()
                if shopish.contains(".") || shopish.contains("shop") || shopish.contains("store") || shopish == shopish.uppercased()
                    || ["zalando", "asos", "notino", "lookfantastic", "ikea", "etsy", "amazon", "sephora", "douglas", "pandora", "zara", "h&m"].contains(where: { shopish.contains($0) }) {
                    t = parts.dropLast().joined(separator: sep)
                }
            }
        }
        // "… — мужская туалетная вода": a dash followed by a lowercase description.
        if let r = t.range(of: "\\s[—–-]\\s\\p{Ll}", options: .regularExpression) {
            let head = String(t[..<r.lowerBound])
            if head.split(separator: " ").count >= 2 { t = head }
        }
        t = t.replacingOccurrences(of: "\\[[^\\]]*\\]", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\(([^)]*)\\)", with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-–—|"))
    }

    static func tokens(_ s: String) -> [String] {
        s.split(whereSeparator: { $0 == " " }).map(String.init)
    }

    /// Tokens with "125" + "ml" joined into one size token.
    static func mergedTokens(_ s: String) -> [String] {
        let units: Set<String> = ["ml", "мл", "l", "g", "гр", "kg", "cm", "см", "mm", "мм", "oz", "gb", "tb", "w", "mah", "inch"]
        var out: [String] = []
        for t in tokens(s) {
            let bare = t.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ",.;"))
            if units.contains(bare), let last = out.last, last.allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }) {
                out[out.count - 1] = last + t
            } else {
                out.append(t)
            }
        }
        return out
    }

    static func isDescriptor(_ lw: String) -> Bool {
        if descriptors.contains(lw) { return true }
        if lw.contains("/") { return true }                  // "white/university red", "Grey/White"
        return false
    }

    /// "125 ml", "46cm", "80x28x202", "XL", "EU 42", "2'x3'"
    static func isSize(_ w: String) -> Bool {
        let l = w.lowercased()
        if l.range(of: "^\\d+([.,]\\d+)?(ml|мл|l|g|гр|g\\.|kg|cm|см|mm|мм|oz|fl|gb|tb|w|mah|inch|\"|'|’)$", options: .regularExpression) != nil { return true }
        if l.range(of: "^\\d+([.,]\\d+)?[x×]\\d+", options: .regularExpression) != nil { return true }
        if ["ml", "мл", "cm", "см", "mm", "g", "kg", "l", "oz", "xs", "s", "m", "xl", "xxl", "xxxl", "gb", "tb"].contains(l) { return true }
        return false
    }

    /// Article numbers: long letter+digit mixes ("BJ551B10", "559522C00", "JPG04036"). Short model numbers stay ("310C", "GM2").
    static func isCode(_ w: String) -> Bool {
        let letters = w.filter(\.isLetter).count, digits = w.filter(\.isNumber).count
        // Hyphenated models are what people say ("WH-1000XM5", "EOS R50-V"); article numbers rarely have hyphens.
        if w.contains("-") && letters >= 2 && w.count <= 14 { return false }
        if digits >= 4 && letters >= 1 && w.count >= 7 { return true }
        if digits >= 6 && letters == 0 { return true }
        return false
    }

    /// Two or more ALL-CAPS model words ("AIR FORCE 1") read better in title case; a single one ("BILLY") stays.
    static func fixCase(_ words: [String]) -> [String] {
        let caps = words.filter { $0.count >= 3 && $0 == $0.uppercased() && $0.contains(where: \.isLetter) }
        guard caps.count >= 2 else { return words }
        return words.map { $0.count >= 3 && $0 == $0.uppercased() && $0.contains(where: \.isLetter) ? $0.capitalized : $0 }
    }

    static func wordRange(of phrase: String, in text: String) -> Range<String.Index>? {
        var search = text.startIndex..<text.endIndex
        while let r = text.range(of: phrase, options: [], range: search) {
            let beforeOK = r.lowerBound == text.startIndex || !text[text.index(before: r.lowerBound)].isLetter
            let afterOK = r.upperBound == text.endIndex || !text[r.upperBound].isLetter
            if beforeOK && afterOK { return r }
            search = r.upperBound..<text.endIndex
        }
        return nil
    }
}
