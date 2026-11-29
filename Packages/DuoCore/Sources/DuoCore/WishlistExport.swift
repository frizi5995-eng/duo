import Foundation

/// What leaves the app when a wishlist is shared. Private notes, purchase status and priority have no field
/// here on purpose: they cannot leak into an export by accident.
public struct WishExportItem: Equatable, Sendable {
    public var title: String
    public var priceText: String
    public var details: String
    public var urlString: String

    public init(title: String, priceText: String = "", details: String = "", urlString: String = "") {
        self.title = title; self.priceText = priceText; self.details = details; self.urlString = urlString
    }
}

public enum WishlistTextExport {
    /// Plain text with links, ready for any messenger.
    public static func make(heading: String, items: [WishExportItem]) -> String {
        var lines: [String] = []
        let head = heading.trimmingCharacters(in: .whitespacesAndNewlines)
        if !head.isEmpty { lines.append(head); lines.append("") }
        for (index, item) in items.enumerated() {
            var first = "\(index + 1). \(item.title.trimmingCharacters(in: .whitespacesAndNewlines))"
            let price = item.priceText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !price.isEmpty { first += " — \(price)" }
            lines.append(first)
            let details = item.details.trimmingCharacters(in: .whitespacesAndNewlines)
            if !details.isEmpty { lines.append("   \(details)") }
            let url = item.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            if !url.isEmpty { lines.append("   \(url)") }
        }
        return lines.joined(separator: "\n")
    }
}

/// Search used by every list: all words of the query must occur somewhere in the item's text.
public enum SearchMatcher {
    public static func matches(query: String, in fields: [String]) -> Bool {
        let words = fold(query).split(separator: " ")
        guard !words.isEmpty else { return true }
        let haystack = fold(fields.joined(separator: " "))
        return words.allSatisfy { haystack.contains($0) }
    }

    /// Case-insensitive, and "ё" equals "е" — the way people actually type in Russian.
    static func fold(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }
}
