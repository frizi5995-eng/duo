import Foundation

/// Limits that keep link processing fast and harmless, whatever a site sends back.
public enum FetchLimits {
    /// Bytes read from one page. Product pages can be large; structured data sits well before this point.
    public static let maxPageBytes = 3_000_000
    /// Bytes read for JSON answers (oEmbed, Shopify product JSON).
    public static let maxJSONBytes = 1_000_000
    /// Bytes accepted for one picture.
    public static let maxImageBytes = 12_000_000
    public static let maxRedirects = 8
    public static let requestTimeout: TimeInterval = 12
    public static let resourceTimeout: TimeInterval = 20
    /// Requests one link may cause in total (page variants, oEmbed, product JSON).
    public static let maxRequestsPerLink = 6
}

/// Decides whether Duo may fetch a URL at all: only public http(s) addresses.
/// Blocks local and private networks so that a pasted or redirected link can never reach a device on the home network.
public enum URLSafety {

    public static func isAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return false }
        guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return false }
        let host = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let port = url.port, ![80, 443, 8080, 8443].contains(port) { return false }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") || host.hasSuffix(".internal")
            || host.hasSuffix(".lan") || host.hasSuffix(".home") || host.hasSuffix(".arpa") {
            return false
        }
        if let v4 = ipv4(host) { return !isPrivate(v4) }
        // Short and hex IPv4 forms ("127.1", "0x7f.0.0.1", "2130706433") that resolvers still accept.
        if host.range(of: "^(0x[0-9a-f]+|[0-9]+)(\\.(0x[0-9a-f]+|[0-9]+))*\\.?$", options: .regularExpression) != nil { return false }
        if host.contains(":") { return !isPrivateIPv6(host) }
        // A bare word without a dot is an intranet name.
        return host.contains(".")
    }

    static func ipv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        // "0177.0.0.1" is octal 127 for some resolvers: leading zeros are not a plain address.
        if parts.contains(where: { $0.count > 1 && $0.hasPrefix("0") }) { return nil }
        let nums = parts.compactMap { Int($0) }
        guard nums.count == 4, nums.allSatisfy({ (0...255).contains($0) }) else { return nil }
        return nums
    }

    static func isPrivate(_ ip: [Int]) -> Bool {
        switch (ip[0], ip[1]) {
        case (0, _), (10, _), (127, _): return true
        case (169, 254): return true
        case (172, 16...31): return true
        case (192, 168): return true
        case (100, 64...127): return true      // carrier-grade NAT, also used by VPN meshes
        case (198, 18...19): return true
        case (224...255, _): return true
        default: return false
        }
    }

    static func isPrivateIPv6(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "::" || h == "::1" || h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80") || h.hasPrefix("::ffff:")
    }
}

/// Recognises pages that are not the content itself: bot challenges, consent and login walls, error shells.
/// Their titles ("Just a moment…", "Access Denied") must never become an item's name.
public enum Interstitial {
    /// Titles that are never content, whatever else the page carries.
    static let hardTitleMarkers = [
        "just a moment", "attention required", "access denied", "are you a robot", "robot check", "captcha",
        "pardon our interruption", "security check", "verify you are human", "please wait", "request blocked",
        "403 forbidden", "404 not found", "page not found", "error 404", "sorry, you have been blocked",
        "before you continue", "down for maintenance", "under maintenance", "site maintenance", "temporarily unavailable",
        "service unavailable", "we'll be back", "we’ll be back", "technische wartung",
    ]
    /// Generic titles that only mean "no content" when the page has no content metadata either.
    static let softTitleMarkers = ["consent", "log in", "login • instagram", "sign in", "instagram", "tiktok - make your day", "youtube", "pinterest"]
    static var titleMarkers: [String] { hardTitleMarkers + softTitleMarkers }
    static let bodyMarkers = [
        "cf-browser-verification", "cf-chl-", "challenge-platform", "/cdn-cgi/challenge", "datadome", "px-captcha",
        "perimeterx", "_incapsula_resource", "captcha-delivery.com", "g-recaptcha", "h-captcha",
    ]

    /// True when the page is a gate. Generic site titles ("Instagram", "YouTube") only count when the page carries
    /// no content metadata at all.
    public static func isGate(title: String?, html: String, hasContentMetadata: Bool, finalURL: URL?) -> Bool {
        if let host = finalURL?.host?.lowercased(), host.hasPrefix("consent.") || host.hasPrefix("accounts.") { return true }
        if let path = finalURL?.path.lowercased(), path.hasPrefix("/accounts/login") || path == "/login" { return true }
        let head = String(html.prefix(60_000)).lowercased()
        if bodyMarkers.contains(where: { head.contains($0) }) && !hasContentMetadata { return true }
        guard let t = title?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) else { return !hasContentMetadata && html.count < 4000 }
        if t.isEmpty { return !hasContentMetadata }
        if hardTitleMarkers.contains(where: { t.contains($0) }) { return true }
        if !hasContentMetadata && titleMarkers.contains(where: { t == $0 || t.hasPrefix($0) }) { return true }
        return false
    }
}
