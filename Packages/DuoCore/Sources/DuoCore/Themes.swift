import Foundation

/// Visual atmosphere of a screen. Stored by raw value (collections keep the user's choice); `auto` means "derive
/// from name and content". Values unknown to an older version read as `auto` there, so adding cases is safe.
public enum CollectionTheme: String, CaseIterable, Codable, Sendable {
    case auto, neutral
    case winter, alpine, christmas, romance, summer, mediterranean, spring, autumn, travel
    /// Wishlist only: "my wishes" (calm, stylish) and "our wishes" (warm, together).
    case classic, together

    /// Themes a user can pick explicitly for a collection (everything except `auto`).
    public static var concrete: [CollectionTheme] { allCases.filter { $0 != .auto } }
}

public enum ThemeDetector {

    /// Theme for a collection from its name (strongest signal) and the items in it.
    ///
    /// Precedence: holiday > season (with place) > romance > travel. Place refines a season:
    /// "Италия зимой", "Ski Dolomiti" → alpine winter; "Италия летом", "Amalfi estate" → Mediterranean summer.
    /// Weak or mixed evidence → neutral, so the look never jumps around on a single word.
    public static func theme(name: String, itemTexts: [Classifier.Input] = []) -> CollectionTheme {
        var fromName: [ThemeTag: Double] = [:]
        // The name counts like hashtags: short and deliberate.
        for s in Classifier.themeScores(Classifier.Input(hashtags: Classifier.words(name))) { fromName[s.value, default: 0] += s.score * 1.5 }
        // A season, holiday or mood in the name is the user's own word for the collection: it decides, and only
        // places in the name refine it ("Летние" stays summer even when the items are Italian).
        let named = decide(fromName)
        if named != .neutral && named != .travel { return named }

        // Otherwise the content may add or refine the atmosphere: every clear atmosphere of an item is a vote, and
        // a tag needs many items to count.
        var scores = fromName
        if !itemTexts.isEmpty {
            var votes: [ThemeTag: Int] = [:]
            for input in itemTexts.prefix(60) {
                for t in Classifier.themeScores(input) where t.score >= 2 { votes[t.value, default: 0] += 1 }
            }
            let n = Double(min(itemTexts.count, 60))
            for (tag, v) in votes where Double(v) / n >= 0.4 && v >= 2 { scores[tag, default: 0] += 2 + Double(v) / n * 2 }
        }
        return decide(scores)
    }

    /// Precedence: holiday > season (refined by place) > romance > mountains > sea > travel.
    static func decide(_ scores: [ThemeTag: Double]) -> CollectionTheme {
        let strongest = scores.values.max() ?? 0
        guard strongest >= 2 else { return .neutral }
        /// A tag that really counts: absolute evidence and not drowned by a much stronger one.
        func has(_ tag: ThemeTag) -> Bool {
            guard let s = scores[tag] else { return false }
            return s >= 2 && s >= strongest * 0.45
        }
        /// A place that refines a season needs less (it is a qualifier, not the main signal).
        func near(_ tag: ThemeTag) -> Bool { (scores[tag] ?? 0) >= 1.5 }

        if has(.christmas) { return .christmas }
        if has(.winter) { return near(.italy) || near(.mountains) ? .alpine : .winter }
        if has(.autumn) { return .autumn }
        if has(.spring) { return .spring }
        if has(.summer) { return near(.italy) ? .mediterranean : .summer }
        if has(.romance) { return .romance }
        if has(.mountains) { return .alpine }
        if has(.sea) { return near(.italy) ? .mediterranean : .summer }
        if has(.travel) || has(.italy) { return .travel }
        return .neutral
    }
}

/// Decides whether a saved item belongs to one of the user's existing collections.
/// Collections are never created automatically; an item is only *added* when the evidence is strong.
public enum CollectionMatcher {

    public struct Candidate: Equatable {
        public let id: String
        public let name: String
        public init(id: String, name: String) { self.id = id; self.name = name }
    }

    public struct Match: Equatable {
        public let id: String
        public let score: Double
        /// Strong enough to add automatically; otherwise only suggested.
        public let confident: Bool
    }

    static let ignoredNameWords: Set<String> = ["мои", "наши", "идеи", "тренды", "снять", "обязательно", "коллекция", "the", "my", "our", "ideas", "to", "do", "list", "и", "в", "на", "and"]

    public static func matches(for input: Classifier.Input, in collections: [Candidate]) -> [Match] {
        let itemThemes = Dictionary(Classifier.themeScores(input).map { ($0.value, ($0.score, $0.hits)) }, uniquingKeysWith: { a, _ in a })
        let itemFields = Classifier.fields(input)
        var out: [Match] = []
        for c in collections {
            let nameWords = Classifier.words(c.name).filter { $0.count >= 3 && !ignoredNameWords.contains($0) && !$0.allSatisfy(\.isNumber) }
            guard !nameWords.isEmpty else { continue }
            var score = 0.0
            var signals = 0
            // 1. The collection name describes an atmosphere the item has ("Зима" ↔ snow, skiing).
            let nameThemes = Classifier.themeScores(Classifier.Input(hashtags: nameWords)).filter { $0.score >= 2 }
            for t in nameThemes {
                if let found = itemThemes[t.value], found.0 >= 1.5 { score += min(found.0, 6); signals += found.1 }
            }
            // 2. The item literally mentions a word of the collection name ("Italy 2026" ↔ #italy).
            let literal = nameWords.map { Keyword(text: $0, kind: $0.count >= 6 ? .stem : .word, weight: 1.25) }
            let lit = Classifier.score(literal, in: itemFields)
            if lit.score > 0 { score += lit.score; signals += lit.hits }
            guard score > 0 else { continue }
            // Confident: strong score from at least two independent signals, or a direct hashtag of the name.
            let confident = score >= 4 && signals >= 2
            out.append(Match(id: c.id, score: score, confident: confident))
        }
        return out.sorted { $0.score > $1.score }
    }
}
