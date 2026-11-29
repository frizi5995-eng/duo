import Foundation

/// Built-in trend categories (shown on cards).
public enum TrendCategory: String, CaseIterable, Codable, Sendable {
    case couple, travel, funny, dance, food, style, beauty, home, fitness, pets, photo, transition, challenge, diy
}

/// Atmosphere tags: seasons, holidays and places. They drive collection matching and collection themes.
public enum ThemeTag: String, CaseIterable, Codable, Sendable {
    case winter, christmas, romance, summer, spring, autumn, travel, italy, mountains, sea
}

/// One keyword rule. `stem` rules match the start of a word (inflections: "снег" → "снега", "снежный"),
/// `word` rules match whole words only ("cat" must not match "vacation"), phrases match word sequences.
struct Keyword {
    enum Kind { case word, stem, phrase }
    let text: String
    let kind: Kind
    let weight: Double
}

/// Local, deterministic classification from words the author actually wrote. No model, no network.
public enum Classifier {

    // MARK: Lexicon (ru · en · lv · it)

    static func kw(_ words: String, _ kind: Keyword.Kind = .word, _ weight: Double = 1) -> [Keyword] {
        words.split(separator: ",").map { Keyword(text: $0.trimmingCharacters(in: .whitespaces).lowercased(), kind: $0.trimmingCharacters(in: .whitespaces).contains(" ") ? .phrase : kind, weight: weight) }
    }

    static let themes: [ThemeTag: [Keyword]] = [
        .winter: kw("snow, snowfall, snowflake, snowflakes, snowman, skiing, ski, skis, snowboard, snowboarding, winter, wintertime, frost, frosty, ice skating, skating rink, igloo, sledding, sled, apres ski, après-ski")
            + kw("снег, снеж, зим, лыж, сноуборд, мороз, каток, коньк, сугроб, санк, ёлочн", .stem)
            + kw("sniegs, sniega, sniegā, ziema, ziemas, ziemā, slēpošana, slēpes, slidotava, slidas, sals")
            + kw("neve, inverno, sciare, sci, nevicata, pattinaggio"),
        .christmas: kw("christmas, xmas, xmastree, santa, new year, newyear, nye, mistletoe, gingerbread, advent, christmastree, holiday season, festive, noel")
            + kw("рождеств, новогод, новый год, дед мороз, ёлк, елк, гирлянд, мандарин", .stem, 1)
            + kw("ziemassvētki, ziemassvētku, jaunais gads, jaungada, piparkūkas, eglīte")
            + kw("natale, capodanno, babbo natale, presepe, panettone", .word, 1.2),
        .romance: kw("couple, couples, boyfriend, girlfriend, love, lovers, date night, date idea, date ideas, first date, datenight, dateidea, dateideas, valentine, valentines, romantic, romance, anniversary, proposal, honeymoon, kiss, husband, wife, wedding, couplegoals")
            + kw("влюбл, романт, свидани, парень, девушк, годовщин, поцелу, свадьб", .stem)
            + kw("любовь, вдвоём, вдвоем, пара, муж, жена")
            + kw("pāris, mīlestība, randiņš, romantisks, puisis, meitene, kāzas")
            + kw("coppia, amore, fidanzato, fidanzata, romantico, appuntamento, san valentino, matrimonio, bacio"),
        .summer: kw("summer, summertime, beach, sunny, sunset, swimming, swim, pool, surf, surfing, tropical, ice cream, sunbathing, bikini, sunscreen")
            + kw("лет, пляж, загар, купани, жарк", .stem) + kw("жара, жару")
            + kw("vasara, vasaras, vasarā, pludmale, jūra, peldēties, saule")
            + kw("estate, spiaggia, mare, sole, gelato, abbronzatura"),
        .spring: kw("spring, springtime, blossom, blossoms, cherry blossom, flowers, flower, tulips, tulip, bloom, blooming, sakura, easter")
            + kw("весн, весен, цветочн, цветени, цветущ, тюльпан, сакур, пасх", .stem) + kw("цветы, цветов, цветами")
            + kw("pavasaris, pavasara, pavasarī, ziedi, zieds, tulpes, lieldienas")
            + kw("primavera, fiori, fiore, tulipani, pasqua"),
        .autumn: kw("autumn, autumnal, fall season, fall vibes, fall leaves, autumn leaves, pumpkin, pumpkins, halloween, harvest, cozy season, foliage")
            + kw("осен, листопад, тыкв", .stem)
            + kw("rudens, rudenī, lapkritis, ķirbis, helovīns")
            + kw("autunno, foglie, zucca"),
        .travel: kw("travel, travelling, traveling, trip, vacation, holiday, holidays, wanderlust, roadtrip, road trip, journey, adventure, hiking, hike, flight, airport, hotel, backpacking, explore, getaway, weekend getaway")
            + kw("путешеств, поездк, отпуск, турист, перелёт, самолёт, отел, поход", .stem)
            + kw("ceļojums, ceļot, atvaļinājums, brīvdienas, lidosta, viesnīca, pārgājiens")
            + kw("viaggio, viaggiare, vacanza, vacanze, avventura, gita, escursione"),
        .italy: kw("italy, italia, italian, rome, roma, milan, milano, venice, venezia, florence, firenze, tuscany, toscana, amalfi, positano, sicily, sicilia, naples, napoli, dolomites, dolomiti, canazei, cortina, lake como, lago di como, capri, sardinia, sardegna, verona, bologna, puglia, cinque terre")
            + kw("итал, рим, милан, венеци, флоренц, тоскан, амальфи, сицили, неапол, доломит", .stem, 1.5)
            + kw("itālija, itālijā, roma, venēcija"),
        .mountains: kw("mountains, mountain, alps, alpine, peak, summit, dolomites, dolomiti, canazei, chalet")
            + kw("гор, альп", .stem)
            + kw("kalni, alpi, montagna, montagne"),
        .sea: kw("sea, ocean, beach, seaside, coast, waves, boat, sailing, yacht")
            + kw("мор, океан, побережь", .stem)
            + kw("jūra, jūrmala, pludmale, mare, oceano, costa, spiaggia"),
    ]

    static let categories: [TrendCategory: [Keyword]] = [
        .couple: kw("couple, couples, boyfriend, girlfriend, bf, gf, relationship, husband, wife, date night, couplegoals")
            + kw("пар, парень, парн, девушк, отношени, свидани, вдвоём, вдвоем, муж, жен", .stem)
            + kw("pāris, puisis, meitene, coppia, fidanzato, fidanzata"),
        .travel: themes[.travel]! + themes[.italy]!,
        .funny: kw("funny, prank, humor, humour, comedy, lol, lmao, meme, joke, hilarious")
            + kw("смешн, прикол, юмор, пранк, ржак, мем, шутк", .stem) + kw("smieklīgi, joks, divertente, scherzo"),
        .dance: kw("dance, dancing, dancer, choreo, choreography, dancechallenge") + kw("танц, хорео", .stem) + kw("deja, dejot, ballo, ballare"),
        .food: kw("recipe, food, cook, cooking, baking, bake, restaurant, cafe, coffee, dinner, breakfast, lunch, foodie, pasta, pizza, dessert")
            + kw("рецепт, приготов, вкусн, ресторан, кафе, кофе, ужин, завтрак, выпечк", .stem) + kw("еда, еды, готовим, готовить, готовка")
            + kw("recepte, ēdiens, kafija, vakariņas, brokastis, ricetta, cucina, cena, colazione"),
        .style: kw("outfit, ootd, fashion, style, lookbook, wardrobe, grwm, outfitideas") + kw("стил, образ, одежд, гардероб, аутфит, мод", .stem)
            + kw("stils, apģērbs, moda, vestito"),
        .beauty: kw("makeup, skincare, hair, hairstyle, nails, beauty, manicure, grwm") + kw("макияж, уходов, причёск, прическ, маникюр, ногт", .stem) + kw("уход за кожей, уход за лицом, уход за волосами")
            + kw("grims, mati, nagi, trucco, capelli, unghie"),
        .home: kw("decor, interior, cozy, apartment, room, homedecor, roomtour, diyhome") + kw("интерьер, декор, уют, квартир, комнат", .stem)
            + kw("interjers, dzīvoklis, arredamento, casa"),
        .fitness: kw("workout, fitness, gym, yoga, pilates, running, run, training") + kw("трениров, фитнес, йог, пилатес, спорт, бег", .stem)
            + kw("treniņš, sporta zāle, palestra, allenamento"),
        .pets: kw("dog, dogs, cat, cats, puppy, kitten, pet, pets, doggo") + kw("собак, кошк, щен, котён, котен, кот, питом", .stem)
            + kw("suns, kaķis, cane, gatto"),
        .photo: kw("photo idea, photo ideas, photoideas, photoshoot, pose, poses, photography, picture ideas, photoinspo")
            + kw("фотоиде, фотосесс, позы, поза, идея для фото, идеи для фото", .stem) + kw("fotosesija, servizio fotografico, foto"),
        .transition: kw("transition, transitions, edit, capcut, editing") + kw("переход, монтаж", .stem),
        .challenge: kw("challenge, trend, trending, trendalert") + kw("челлендж, тренд, флешмоб", .stem) + kw("izaicinājums, sfida"),
        .diy: kw("diy, handmade, craft, crafts, lifehack, hack, hacks, tutorial") + kw("своими руками, лайфхак, поделк, хендмейд", .stem)
            + kw("pašu rokām, fai da te"),
    ]

    // MARK: Scoring

    public struct Input {
        public var title: String?
        public var text: String?
        public var hashtags: [String]
        public var keywords: [String]
        public var place: String?
        public init(title: String? = nil, text: String? = nil, hashtags: [String] = [], keywords: [String] = [], place: String? = nil) {
            self.title = title; self.text = text; self.hashtags = hashtags; self.keywords = keywords; self.place = place
        }
    }

    /// Words of a field, lowercased, punctuation and emoji removed.
    static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: "'’-")).inverted)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'’-")) }
            .filter { !$0.isEmpty }
    }

    /// Hashtag "#WinterWonderland" / "#winter_vibes" → ["winterwonderland", "winter", "wonderland", "vibes"].
    static func hashtagWords(_ tag: String) -> [String] {
        var out = [tag.lowercased()]
        var parts: [String] = []
        var current = ""
        for ch in tag {
            if ch == "_" || ch == "-" { if !current.isEmpty { parts.append(current) }; current = ""; continue }
            if ch.isUppercase, !current.isEmpty, !(current.last?.isUppercase ?? false) { parts.append(current); current = "" }
            current.append(ch)
        }
        if !current.isEmpty { parts.append(current) }
        if parts.count > 1 { out += parts.map { $0.lowercased() } }
        return out
    }

    struct Field {
        let words: [String]
        let joined: String
        let weight: Double
        /// Long compound hashtags ("italytravel") may contain a keyword; only keywords of 5+ letters are looked for inside.
        let allowInside: Bool
    }

    static func fields(_ input: Input) -> [Field] {
        var out: [Field] = []
        if let t = input.title { let w = words(t); out.append(Field(words: w, joined: " " + w.joined(separator: " ") + " ", weight: 1.5, allowInside: false)) }
        if let t = input.text { let w = words(t); out.append(Field(words: w, joined: " " + w.joined(separator: " ") + " ", weight: 1, allowInside: false)) }
        let tagWords = input.hashtags.flatMap(hashtagWords)
        if !tagWords.isEmpty { out.append(Field(words: tagWords, joined: " " + tagWords.joined(separator: " ") + " ", weight: 2, allowInside: true)) }
        let kw = input.keywords.flatMap { words($0) }
        if !kw.isEmpty { out.append(Field(words: kw, joined: " " + kw.joined(separator: " ") + " ", weight: 1, allowInside: false)) }
        if let p = input.place { let w = words(p); out.append(Field(words: w, joined: " " + w.joined(separator: " ") + " ", weight: 2.5, allowInside: false)) }
        return out
    }

    /// Score of one rule set. Each keyword counts once per field, so a repeated word cannot outvote other signals.
    static func score(_ rules: [Keyword], in fields: [Field]) -> (score: Double, hits: Int) {
        var total = 0.0
        var hits = 0
        for f in fields {
            var matchedHere = Set<String>()
            for k in rules where !matchedHere.contains(k.text) {
                var hit = false
                switch k.kind {
                case .phrase:
                    hit = f.joined.contains(" " + k.text + " ") || (f.allowInside && f.words.contains { $0 == k.text.replacingOccurrences(of: " ", with: "") })
                case .word:
                    hit = f.words.contains(k.text) || (f.allowInside && k.text.count >= 5 && f.words.contains { $0.count > k.text.count && $0.contains(k.text) })
                case .stem:
                    hit = k.text.contains(" ") ? f.joined.contains(" " + k.text) : f.words.contains { $0.hasPrefix(k.text) && $0.count <= k.text.count + 7 }
                    // Very short stems ("лет", "мор", "гор", "кот") only as whole words or with a typical ending.
                    if hit && k.text.count <= 3 {
                        hit = f.words.contains { Self.shortStemOK(k.text, $0) }
                    }
                }
                if hit {
                    matchedHere.insert(k.text)
                    total += k.weight * f.weight
                    hits += 1
                }
            }
        }
        return (total, hits)
    }

    /// "лет" → "лето/летом/летний" but not "лётчик"/"летать"; "мор" → "море/моря" but not "морковь".
    static func shortStemOK(_ stem: String, _ word: String) -> Bool {
        let allowed: [String: [String]] = [
            "лет": ["лето", "летом", "летний", "летняя", "летнее", "летние", "летнего", "летней", "лета"],
            "мор": ["море", "моря", "морем", "морской", "морская", "морское", "морю"],
            "гор": ["горы", "гора", "горах", "горный", "горная", "горное", "гору", "горам"],
            "кот": ["кот", "кота", "котик", "котики", "коты", "коту"],
            "пар": ["пара", "пары", "паре", "парой", "парам"],
            "жен": ["жена", "жены", "жене", "жену", "женой"],
            "рим": ["рим", "рима", "риме", "римом", "римский"],
            "мод": ["мода", "моды", "моде", "модно", "модный", "модная", "модные", "модный"],
            "муж": ["муж", "мужа", "мужу", "мужем", "муже"],
            "бег": ["бег", "бега", "бегом", "бегать", "бегаю"],
        ]
        // Listed stems accept only their listed forms ("10 лет" is years, not summer).
        if let forms = allowed[stem] { return forms.contains(word) }
        return word == stem || (word.hasPrefix(stem) && word.count <= stem.count + 3)
    }

    public struct Scored<T> {
        public let value: T
        public let score: Double
        public let hits: Int
    }

    public static func themeScores(_ input: Input) -> [Scored<ThemeTag>] {
        let f = fields(input)
        return ThemeTag.allCases.compactMap { tag in
            let s = score(themes[tag] ?? [], in: f)
            return s.score > 0 ? Scored(value: tag, score: s.score, hits: s.hits) : nil
        }.sorted { $0.score > $1.score }
    }

    public static func categoryScores(_ input: Input) -> [Scored<TrendCategory>] {
        let f = fields(input)
        let order = TrendCategory.allCases
        return order.compactMap { c in
            let s = score(categories[c] ?? [], in: f)
            return s.score > 0 ? Scored(value: c, score: s.score, hits: s.hits) : nil
        }.sorted { a, b in a.score != b.score ? a.score > b.score : (order.firstIndex(of: a.value)! < order.firstIndex(of: b.value)!) }
    }

    /// Categories worth showing: a clear signal (a hashtag, or the word in title/text), at most `limit`.
    public static func categories(_ input: Input, limit: Int = 2) -> [TrendCategory] {
        let scored = categoryScores(input).filter { $0.score >= 1.5 }
        guard let best = scored.first else { return [] }
        // Places add up quickly (title + caption + tagged place), so the second category only needs a third of the first.
        return scored.filter { $0.score >= best.score * 0.35 }.prefix(limit).map { $0.value }
    }

    /// Atmosphere tags with enough evidence: score ≥ 1.5 (a hashtag, a title word, or two words in the caption).
    public static func themeTags(_ input: Input) -> [ThemeTag] {
        themeScores(input).filter { $0.score >= 1.5 }.map { $0.value }
    }
}

/// Kept for compatibility with 1.x callers: categories from title and caption.
public enum CategorySuggester {
    public static func suggest(title: String?, summary: String?, limit: Int = 2) -> [TrendCategory] {
        let tags = TextTools.hashtags(in: [title, summary].compactMap { $0 }.joined(separator: " "))
        return Classifier.categories(.init(title: title, text: summary, hashtags: tags), limit: limit)
    }
}
