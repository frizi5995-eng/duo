import Foundation

/// The few parts of an HTML page that carry link-preview data.
public struct HTMLMeta: Sendable {
    /// `<meta property|name|itemprop="…" content="…">`, keys lowercased, first occurrence wins.
    public var meta: [String: String] = [:]
    public var title: String?
    public var canonical: String?
    /// Raw `<script type="application/ld+json">` bodies.
    public var jsonLD: [String] = []
    /// Bodies of data scripts that some sites embed, keyed by script id.
    public var dataScripts: [String: String] = [:]

    public init() {}

    public func first(_ keys: String...) -> String? {
        for k in keys {
            if let v = meta[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        return nil
    }
}

public enum HTMLMetaParser {

    static let dataScriptIDs = ["__UNIVERSAL_DATA_FOR_REHYDRATION__", "SIGI_STATE"]

    public static func parse(_ html: String) -> HTMLMeta {
        var out = HTMLMeta()
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)

        if let re = try? NSRegularExpression(pattern: #"<meta\b([^>]*)>"#, options: [.caseInsensitive]) {
            re.enumerateMatches(in: html, options: [], range: full) { m, _, _ in
                guard let m else { return }
                let attrs = attributes(ns.substring(with: m.range(at: 1)))
                guard let content = attrs["content"] else { return }
                for keyAttr in ["property", "name", "itemprop"] {
                    if let key = attrs[keyAttr]?.lowercased(), !key.isEmpty, out.meta[key] == nil {
                        out.meta[key] = decodeEntities(content)
                    }
                }
            }
        }

        if let t = capture(#"<title\b[^>]*>(.*?)</title>"#, in: html) {
            let cleaned = decodeEntities(t).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { out.title = cleaned }
        }

        if let re = try? NSRegularExpression(pattern: #"<link\b([^>]*)>"#, options: [.caseInsensitive]) {
            re.enumerateMatches(in: html, options: [], range: full) { m, _, stop in
                guard let m else { return }
                let attrs = attributes(ns.substring(with: m.range(at: 1)))
                if attrs["rel"]?.lowercased() == "canonical", let href = attrs["href"], !href.isEmpty {
                    out.canonical = decodeEntities(href)
                    stop.pointee = true
                }
            }
        }

        if let re = try? NSRegularExpression(pattern: #"<script\b([^>]*)>(.*?)</script>"#, options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            re.enumerateMatches(in: html, options: [], range: full) { m, _, _ in
                guard let m else { return }
                let attrs = attributes(ns.substring(with: m.range(at: 1)))
                if attrs["type"]?.lowercased() == "application/ld+json" {
                    out.jsonLD.append(ns.substring(with: m.range(at: 2)))
                } else if let id = attrs["id"], dataScriptIDs.contains(id) {
                    out.dataScripts[id] = ns.substring(with: m.range(at: 2))
                }
            }
        }
        return out
    }

    /// Parses `a="b" c='d' e=f` into a dictionary with lowercased names.
    static func attributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: #"([a-zA-Z_:][a-zA-Z0-9_:.-]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#, options: []) else { return out }
        let ns = s as NSString
        re.enumerateMatches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            let name = ns.substring(with: m.range(at: 1)).lowercased()
            var value = ""
            for g in 2...4 where m.range(at: g).location != NSNotFound {
                value = ns.substring(with: m.range(at: g)); break
            }
            if out[name] == nil { out[name] = value }
        }
        return out
    }

    static func capture(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        return r.location == NSNotFound ? nil : ns.substring(with: r)
    }

    // MARK: Entities

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "laquo": "«", "raquo": "»",
        "mdash": "—", "ndash": "–", "hellip": "…", "rsquo": "’", "lsquo": "‘", "ldquo": "“", "rdquo": "”",
        "euro": "€", "pound": "£", "copy": "©", "reg": "®", "trade": "™", "middot": "·", "bull": "•",
        "deg": "°", "times": "×", "shy": "",
    ]

    /// Decodes the HTML entities that occur in titles and descriptions (named, decimal and hex).
    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        guard let re = try? NSRegularExpression(pattern: #"&(#[xX][0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z][a-zA-Z0-9]{1,10});"#, options: []) else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        for m in re.matches(in: s, options: [], range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let body = ns.substring(with: m.range(at: 1))
            var replacement: String?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                if let v = UInt32(body.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
            } else if body.hasPrefix("#") {
                if let v = UInt32(body.dropFirst(1)), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
            } else {
                replacement = named[body] ?? named[body.lowercased()]
            }
            result += replacement ?? ns.substring(with: m.range)
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    // MARK: Text decoding

    /// Decodes page bytes: UTF-8 first, then the charset named by the server or the page, then Latin-1.
    public static func decodeText(_ data: Data, contentType: String?) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        var label = contentType.flatMap { LinkClassifier.firstMatch(#"charset\s*=\s*["']?([A-Za-z0-9_-]+)"#, in: $0, options: [.caseInsensitive], group: 1) }
        if label == nil {
            let head = String(decoding: data.prefix(4096), as: UTF8.self)
            label = LinkClassifier.firstMatch(#"charset\s*=\s*["']?([A-Za-z0-9_-]+)"#, in: head, options: [.caseInsensitive], group: 1)
        }
        let encoding: String.Encoding? = {
            switch label?.lowercased() {
            case "windows-1251", "cp1251": return .windowsCP1251
            case "windows-1252", "cp1252": return .windowsCP1252
            case "iso-8859-1", "latin1": return .isoLatin1
            case "utf-16": return .utf16
            default: return nil
            }
        }()
        if let encoding, let s = String(data: data, encoding: encoding) { return s }
        // Lossy UTF-8 keeps every valid character and never fails.
        return String(decoding: data, as: UTF8.self)
    }
}
