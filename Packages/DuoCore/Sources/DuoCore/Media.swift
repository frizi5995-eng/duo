import Foundation

/// Facts about a video or post that the platform states publicly. Every field is optional.
public struct MediaDetails: Codable, Equatable, Sendable {
    public var hashtags: [String] = []
    /// "Song title — Artist". The platform's generic "original sound" is not a song and is left out.
    public var music: String?
    public var durationSeconds: Int?
    /// A place only when the post is explicitly tagged with one.
    public var place: String?
    public var publishedAt: Date?

    public init() {}

    var isEmpty: Bool { hashtags.isEmpty && music == nil && durationSeconds == nil && place == nil }

    mutating func fillMissing(from o: MediaDetails) {
        for h in o.hashtags where !hashtags.contains(where: { $0.caseInsensitiveCompare(h) == .orderedSame }) { hashtags.append(h) }
        if music == nil { music = o.music }
        if durationSeconds == nil { durationSeconds = o.durationSeconds }
        if place == nil { place = o.place }
        if publishedAt == nil { publishedAt = o.publishedAt }
    }
}

public enum TextTools {

    /// Hashtags in order of appearance, without "#", deduplicated case-insensitively.
    public static func hashtags(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: "(?:^|[^\\p{L}\\p{N}_&])#([\\p{L}\\p{N}_]{2,40})", options: []) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: m.range(at: 1))
            if tag.allSatisfy({ $0.isNumber }) { continue }
            if !out.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) { out.append(tag) }
        }
        return out
    }

    /// ISO-8601 duration ("PT1M2S", "PT58S", "P0DT1H") → seconds.
    public static func isoDuration(_ s: String) -> Int? {
        guard s.uppercased().hasPrefix("P") else { return Int(s) }
        var total = 0.0, number = "", inTime = false, found = false
        for ch in s.uppercased().dropFirst() {
            if ch.isNumber || ch == "." { number.append(ch); continue }
            if ch == "T" { inTime = true; continue }
            let v = Double(number) ?? 0
            number = ""
            switch ch {
            case "D": total += v * 86400; found = true
            case "H": total += v * 3600; found = true
            case "M": total += inTime ? v * 60 : v * 2_592_000; found = true
            case "S": total += v; found = true
            case "W": total += v * 604_800; found = true
            default: break
            }
        }
        return found && total > 0 ? Int(total.rounded()) : nil
    }

    /// The meaningful part of a caption: without trailing hashtag walls, @mention lists, links and emoji runs,
    /// at most `maxSentences` sentences. The original caption is kept separately; this is only for display.
    public static func condense(_ caption: String, maxSentences: Int = 2, maxLength: Int = 220) -> String {
        var lines = caption.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }
        lines = lines.filter { line in
            guard !line.isEmpty else { return false }
            let words = line.split(separator: " ")
            let tagLike = words.filter { $0.hasPrefix("#") || $0.hasPrefix("@") }.count
            if !words.isEmpty && Double(tagLike) / Double(words.count) > 0.6 { return false }    // hashtag / mention walls
            if line.lowercased().hasPrefix("http") { return false }
            return true
        }
        // Each line is a sentence of its own ("Summer in Positano 🍋⏎Best gelato…" → first sentence "Summer in Positano 🍋").
        var sentences: [String] = []
        for rawLine in lines {
            var text = rawLine.replacingOccurrences(of: "https?://\\S+", with: "", options: .regularExpression)
            // Trailing hashtags and mentions after the last real word.
            while let r = text.range(of: "\\s*[#@][\\p{L}\\p{N}_.]+\\s*$", options: .regularExpression) { text.removeSubrange(r) }
            // Hashtags inside a sentence keep their word: "#Italy trip" → "Italy trip".
            text = text.replacingOccurrences(of: "(?<![\\p{L}\\p{N}])#([\\p{L}\\p{N}_]+)", with: "$1", options: .regularExpression)
            text = text.replacingOccurrences(of: "\\s{2,}", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            var current = ""
            for ch in text {
                current.append(ch)
                if ".!?…".contains(ch) {
                    let s = current.trimmingCharacters(in: .whitespaces)
                    if s.count > 1 { sentences.append(s) }
                    current = ""
                }
            }
            let tail = current.trimmingCharacters(in: .whitespaces)
            if !tail.isEmpty { sentences.append(tail) }
        }
        guard !sentences.isEmpty else { return "" }
        var out = ""
        for s in sentences.prefix(maxSentences) {
            let candidate = out.isEmpty ? s : out + " " + s
            if candidate.count > maxLength && !out.isEmpty { break }
            out = candidate
        }
        if out.count > maxLength {
            let cut = String(out.prefix(maxLength))
            if let space = cut.lastIndex(of: " ") { out = String(cut[..<space]) + "…" } else { out = cut + "…" }
        }
        return out
    }

    /// Short card title from a caption: first meaningful line, hashtags and mentions removed, cut at a word boundary.
    public static func shortCaptionTitle(_ caption: String, limit: Int = 70) -> String {
        let condensed = condense(caption, maxSentences: 1, maxLength: 400)
        var line = condensed.isEmpty
            ? (caption.components(separatedBy: .newlines).first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? caption)
            : condensed
        line = line.trimmingCharacters(in: .whitespaces)
        if line.hasSuffix(".") && !line.hasSuffix("...") { line.removeLast() }
        guard line.count > limit else { return line }
        let cut = String(line.prefix(limit))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) > limit / 2 {
            return String(cut[cut.startIndex..<space]).trimmingCharacters(in: CharacterSet(charactersIn: " ,;:—–-")) + "…"
        }
        return cut + "…"
    }
}

/// Platform adapters for trends. They read only what the public page or oEmbed states.
enum MediaAdapters {

    struct TikTokPost {
        var caption: String?
        var author: String?
        var cover: URL?
        var media = MediaDetails()
        var unavailable = false
    }

    static func tiktok(_ page: PageSnapshot) -> TikTokPost? {
        guard let raw = page.dataScripts["__UNIVERSAL_DATA_FOR_REHYDRATION__"] ?? page.dataScripts["SIGI_STATE"],
              let root = PageParser.parseJSON(raw) as? [String: Any] else { return nil }
        let scope = (root["__DEFAULT_SCOPE__"] as? [String: Any]) ?? root
        var post = TikTokPost()
        for key in ["webapp.reflow.video.detail", "webapp.video-detail", "webapp.reflow.photo.detail", "webapp.photo-detail"] {
            guard let detail = scope[key] as? [String: Any] else { continue }
            if let status = detail["statusCode"] as? Int, status != 0 { post.unavailable = true }
            guard let item = (detail["itemInfo"] as? [String: Any])?["itemStruct"] as? [String: Any] else { continue }
            post.unavailable = false
            post.caption = JSONLD.string(item["desc"])
            if let author = item["author"] as? [String: Any] {
                post.author = JSONLD.string(author["nickname"]) ?? JSONLD.string(author["uniqueId"])
            }
            if let video = item["video"] as? [String: Any] {
                for k in ["originCover", "cover", "dynamicCover"] {
                    if let s = video[k] as? String, let u = URL(string: s) { post.cover = u; break }
                }
                if let d = (video["duration"] as? NSNumber)?.intValue, d > 0 { post.media.durationSeconds = d }
            }
            if post.cover == nil, let ip = item["imagePost"] as? [String: Any], let cover = ip["cover"] as? [String: Any],
               let list = (cover["imageURL"] as? [String: Any])?["urlList"] as? [String], let s = list.first, let u = URL(string: s) {
                post.cover = u
            }
            if let music = item["music"] as? [String: Any] {
                let title = JSONLD.string(music["title"]) ?? ""
                let artist = JSONLD.string(music["authorName"]) ?? ""
                let isOriginal = (music["original"] as? Bool) == true || title.lowercased().hasPrefix("original sound")
                    || title.lowercased().hasPrefix("оригинальный звук") || title.lowercased().hasPrefix("son original")
                if !isOriginal && !title.isEmpty { post.media.music = artist.isEmpty ? title : "\(title) — \(artist)" }
            }
            var tags: [String] = []
            for extra in JSONLD.list(item["textExtra"]).compactMap({ $0 as? [String: Any] }) {
                if let h = JSONLD.string(extra["hashtagName"]) { tags.append(h) }
            }
            for ch in JSONLD.list(item["challenges"]).compactMap({ $0 as? [String: Any] }) {
                if let h = JSONLD.string(ch["title"]) { tags.append(h) }
            }
            if let caption = post.caption { tags += TextTools.hashtags(in: caption) }
            var seen = Set<String>()
            post.media.hashtags = tags.filter { seen.insert($0.lowercased()).inserted }
            if let poi = item["poi"] as? [String: Any], let name = JSONLD.string(poi["name"]) { post.media.place = name }
            if let t = (item["createTime"] as? NSNumber)?.doubleValue ?? Double((item["createTime"] as? String) ?? "") {
                post.media.publishedAt = Date(timeIntervalSince1970: t)
            }
            break
        }
        return post
    }

    /// YouTube watch/shorts page: duration and keywords from page metadata or the inline player response.
    static func youtube(_ page: PageSnapshot) -> MediaDetails {
        var m = MediaDetails()
        if let d = page.first("duration").flatMap(TextTools.isoDuration) { m.durationSeconds = d }
        else if let s = LinkClassifier.firstMatch("\"lengthSeconds\"\\s*:\\s*\"(\\d+)\"", in: page.html, group: 1), let v = Int(s), v > 0 {
            m.durationSeconds = v
        }
        let text = [page.first("og:title"), page.first("og:description", "description")].compactMap { $0 }.joined(separator: " ")
        m.hashtags = TextTools.hashtags(in: text)
        return m
    }

    /// VideoObject / SocialMediaPosting in JSON-LD (Pinterest, many video sites).
    static func jsonLDMedia(_ page: PageSnapshot) -> (title: String?, text: String?, author: String?, image: URL?, media: MediaDetails) {
        var m = MediaDetails()
        var title: String?, text: String?, author: String?, image: URL?
        for obj in JSONLD.allObjects(page.jsonLD) {
            let t = JSONLD.types(of: obj)
            guard t.contains("VideoObject") || t.contains("SocialMediaPosting") || t.contains("Article") || t.contains("BlogPosting") else { continue }
            title = title ?? JSONLD.string(obj["name"] ?? obj["headline"])
            text = text ?? JSONLD.string(obj["description"] ?? obj["articleBody"])
            author = author ?? JSONLD.string(obj["author"] ?? obj["creator"])
            image = image ?? JSONLD.images(obj["thumbnailUrl"] ?? obj["image"], page: page).first
            if m.durationSeconds == nil, let d = JSONLD.string(obj["duration"]).flatMap(TextTools.isoDuration) { m.durationSeconds = d }
            if let kw = JSONLD.string(obj["keywords"]) {
                m.hashtags += kw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains(" ") }.prefix(8)
            }
            if m.place == nil, let loc = obj["contentLocation"] ?? obj["locationCreated"] { m.place = JSONLD.string(loc) }
        }
        return (title, text, author, image, m)
    }
}
