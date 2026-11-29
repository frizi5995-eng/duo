import Foundation

/// Built-in trend categories. Free-form grouping is what collections are for.
public enum TrendCategory: String, CaseIterable, Codable, Sendable {
    case couple, travel, funny, dance, food, style, beauty, home, fitness, pets, photo, transition, challenge, diy
}

/// Suggests categories from the words the author actually wrote (caption, title, hashtags).
/// No match → no category: nothing is guessed about a video Duo could not read.
public enum CategorySuggester {

    static let keywords: [TrendCategory: [String]] = [
        .couple: ["couple", "boyfriend", "girlfriend", "relationship", "husband", "wife", "bf", "gf", "datenight", "date night",
                  "пара", "пары", "парень", "парн", "девушк", "любов", "отношени", "вдвоём", "вдвоем", "свидани", "муж", "жена"],
        .travel: ["travel", "trip", "vacation", "wanderlust", "roadtrip", "italy", "paris", "beach", "mountain", "hotel",
                  "путешеств", "поездк", "отпуск", "итали", "париж", "пляж", "горы", "отель", "море", "тур"],
        .funny: ["funny", "prank", "humor", "comedy", "lol", "meme", "joke",
                 "смешн", "прикол", "юмор", "пранк", "ржака", "мем", "шутк"],
        .dance: ["dance", "dancing", "choreo", "choreography", "танец", "танц", "хорео"],
        .food: ["recipe", "food", "cook", "cooking", "baking", "restaurant", "cafe", "coffee", "dinner", "breakfast",
                "рецепт", "еда", "готов", "вкусн", "ресторан", "кафе", "кофе", "ужин", "завтрак", "выпечк"],
        .style: ["outfit", "ootd", "fashion", "style", "lookbook", "wardrobe",
                 "стиль", "образ", "одежд", "гардероб", "аутфит", "мода"],
        .beauty: ["makeup", "skincare", "hair", "hairstyle", "nails", "beauty", "manicure",
                  "макияж", "уход", "причёск", "прическ", "маникюр", "ногти", "бьюти"],
        .home: ["decor", "interior", "cozy", "apartment", "room", "ikea",
                "интерьер", "декор", "уют", "квартир", "комнат"],
        .fitness: ["workout", "fitness", "gym", "yoga", "pilates", "running",
                   "трениров", "фитнес", "йога", "пилатес", "спорт", "бег"],
        .pets: ["dog", "cat", "puppy", "kitten", "pet", "собак", "кошк", "щенок", "котён", "котен", "питом"],
        .photo: ["photo idea", "photoidea", "photoshoot", "pose", "poses", "photography",
                 "фотоиде", "фотосесс", "позы", "поза", "идея для фото", "идеи для фото", "идеи фото"],
        .transition: ["transition", "edit", "capcut", "переход", "монтаж"],
        .challenge: ["challenge", "trend", "челлендж", "тренд", "флешмоб"],
        .diy: ["diy", "handmade", "craft", "lifehack", "hack", "своими руками", "лайфхак", "поделк", "хендмейд"],
    ]

    public static func suggest(title: String?, summary: String?, limit: Int = 2) -> [TrendCategory] {
        let text = " " + [title, summary].compactMap { $0 }.joined(separator: " ").lowercased() + " "
        guard text.count > 2 else { return [] }
        let normalized = text.replacingOccurrences(of: "#", with: " ")
        var scores: [(TrendCategory, Int)] = []
        for category in TrendCategory.allCases {
            var score = 0
            for word in keywords[category] ?? [] {
                // Match at a word start: "dance" hits "dancing" but "cat" must not hit "vacation".
                score += occurrences(of: word, atWordStartIn: normalized)
            }
            if score > 0 { scores.append((category, score)) }
        }
        // Stable order: higher score first, then declaration order.
        let order = TrendCategory.allCases
        scores.sort { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            return (order.firstIndex(of: a.0) ?? 0) < (order.firstIndex(of: b.0) ?? 0)
        }
        return scores.prefix(limit).map { $0.0 }
    }

    static func occurrences(of word: String, atWordStartIn text: String) -> Int {
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let r = text.range(of: word, options: [], range: searchRange) {
            let before = r.lowerBound > text.startIndex ? text[text.index(before: r.lowerBound)] : " "
            if !(before.isLetter || before.isNumber) { count += 1 }
            searchRange = r.upperBound..<text.endIndex
        }
        return count
    }
}
