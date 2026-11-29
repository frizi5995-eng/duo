import Foundation

// Optional AI explanation of a saved trend, through the Claude Messages API (raw HTTP — there is no Swift SDK).
// The key is the user's own and lives in the Keychain; this file only builds requests and reads answers.

public struct TrendAnalysisInput: Sendable {
    public var caption: String
    public var author: String
    public var platformName: String
    /// Cover frame as JPEG, already downscaled by the caller. Optional.
    public var coverJPEG: Data?
    /// Language for the explanation, e.g. "Russian".
    public var languageName: String

    public init(caption: String, author: String, platformName: String, coverJPEG: Data?, languageName: String) {
        self.caption = caption; self.author = author; self.platformName = platformName
        self.coverJPEG = coverJPEG; self.languageName = languageName
    }
}

public struct TrendAnalysisResult: Equatable, Sendable {
    public var summary: String
    public var categories: [TrendCategory]
    /// False when the caption and cover were not enough to tell what the trend is. Then `summary` is empty.
    public var enoughInformation: Bool

    public init(summary: String, categories: [TrendCategory], enoughInformation: Bool) {
        self.summary = summary; self.categories = categories; self.enoughInformation = enoughInformation
    }
}

public enum ClaudeError: Error, Equatable {
    case invalidKey
    case billing
    case modelUnavailable
    case rateLimited
    case overloaded
    case refused
    case badRequest(String)
    case unexpectedAnswer
}

public enum ClaudeAPI {
    public static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let modelsURL = URL(string: "https://api.anthropic.com/v1/models")!
    public static let apiVersion = "2026-10-21"
    public static let defaultModel = "claude-opus-5-5"
    static let fallbackBeta = "server-side-fallback-2026-07-01"

    /// Server-side refusal fallback exists for these model families; other models reject the parameter.
    static func supportsFallbacks(_ model: String) -> Bool {
        ["claude-opus-5", "claude-fable-5", "claude-sonnet-5-5"].contains { model.hasPrefix($0) }
    }

    public static func headers(apiKey: String, model: String) -> [String: String] {
        var h = [
            "Content-Type": "application/json",
            "x-api-key": apiKey,
            "anthropic-version": apiVersion,
        ]
        if supportsFallbacks(model) { h["anthropic-beta"] = fallbackBeta }
        return h
    }

    static let systemPrompt = """
    You help a couple keep a personal library of social-media trends they want to film together. For each saved \
    post you receive only what their app could read from the public page: the caption, the author's name, and \
    sometimes the cover frame. You never see the video itself.

    Explain what the trend is and how to recreate it, in two or three short sentences, so that months later they \
    can tell at a glance what this video was about. Base the explanation only on what you were given. When the \
    caption and the cover do not make the idea clear, set enough_information to false and leave summary empty \
    instead of guessing: they will rely on your words when choosing what to film, so a wrong explanation is worse \
    than none.

    Choose at most two categories, and only ones that clearly fit; an empty list is fine.
    """

    public static func requestBody(model: String, input: TrendAnalysisInput) throws -> Data {
        var content: [[String: Any]] = []
        if let jpeg = input.coverJPEG, !jpeg.isEmpty {
            content.append([
                "type": "image",
                "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()],
            ])
        }
        let caption = input.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = """
        Platform: \(input.platformName)
        Author: \(input.author.isEmpty ? "unknown" : input.author)
        Caption: \(caption.isEmpty ? "(no caption could be read)" : caption)
        \(input.coverJPEG == nil ? "No cover image is available." : "The image is the cover frame of the video.")

        Write the summary in \(input.languageName).
        """
        content.append(["type": "text", "text": text])

        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "enough_information": ["type": "boolean"],
                "summary": ["type": "string"],
                "categories": ["type": "array", "items": ["type": "string", "enum": TrendCategory.allCases.map { $0.rawValue }]],
            ],
            "required": ["enough_information", "summary", "categories"],
            "additionalProperties": false,
        ]
        var body: [String: Any] = [
            "model": model,
            "max_tokens": 16000,
            "system": systemPrompt,
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [["role": "user", "content": content]],
        ]
        if supportsFallbacks(model) { body["fallbacks"] = "default" }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public static func parse(status: Int, body: Data) -> Result<TrendAnalysisResult, ClaudeError> {
        let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
        guard status == 200 else {
            let message = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? "HTTP \(status)"
            switch status {
            case 401: return .failure(.invalidKey)
            case 402: return .failure(.billing)
            case 403, 404: return .failure(.modelUnavailable)
            case 429: return .failure(.rateLimited)
            case 500...599: return .failure(.overloaded)
            default: return .failure(.badRequest(message))
            }
        }
        guard let obj else { return .failure(.unexpectedAnswer) }
        if (obj["stop_reason"] as? String) == "refusal" { return .failure(.refused) }
        guard let blocks = obj["content"] as? [[String: Any]],
              let text = blocks.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String,
              let payload = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any],
              let enough = payload["enough_information"] as? Bool else {
            return .failure(.unexpectedAnswer)
        }
        let summary = (payload["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let categories = (payload["categories"] as? [String] ?? []).compactMap { TrendCategory(rawValue: $0) }
        let usable = enough && !summary.isEmpty
        return .success(TrendAnalysisResult(summary: usable ? summary : "", categories: Array(categories.prefix(2)), enoughInformation: usable))
    }
}
