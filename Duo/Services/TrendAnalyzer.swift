import Foundation
import UIKit
import DuoCore

/// Optional AI explanation of a trend (Claude API, the user's own key).
/// Without a key nothing here runs and the rest of the app works exactly the same.
@MainActor
enum TrendAnalyzer {

    enum Outcome: Equatable {
        case notConfigured
        /// Already analysed earlier — no second request, no second charge.
        case alreadyAnalyzed
        /// Neither a caption nor a cover is available yet, so there is nothing to analyse.
        case nothingToAnalyze
        case done(TrendAnalysisResult)
        case failed(String)
    }

    static var isConfigured: Bool { Keychain.readAPIKey() != nil }

    @discardableResult
    static func analyze(trendID: String, in library: Library) async -> Outcome {
        guard let key = Keychain.readAPIKey() else { return .notConfigured }
        guard let trend = library.trend(id: trendID) else { return .nothingToAnalyze }
        guard trend.aiAnalyzedAt == nil else { return .alreadyAnalyzed }
        let caption = trend.summary.isEmpty ? trend.title : trend.summary
        let imageName = trend.imageName
        guard !caption.isEmpty || imageName != nil else { return .nothingToAnalyze }

        let media = library.media
        let cover: Data? = await Task.detached(priority: .utility) { () -> Data? in
            guard let imageName, let data = try? Data(contentsOf: media.url(for: imageName)),
                  let small = MediaStore.downsample(data, maxPixel: 768) else { return nil }
            return small.jpegData(compressionQuality: 0.8)
        }.value

        let language = Locale.current.language.languageCode?.identifier == "ru" ? "Russian" : "English"
        let input = TrendAnalysisInput(caption: caption, author: trend.author, platformName: trend.platform.displayName,
                                       coverJPEG: cover, languageName: language)
        let model = Prefs.aiModel
        do {
            let body = try ClaudeAPI.requestBody(model: model, input: input)
            let answer = try await library.http.post(ClaudeAPI.messagesURL, headers: ClaudeAPI.headers(apiKey: key, model: model),
                                                     body: body, timeout: 90)
            switch ClaudeAPI.parse(status: answer.status, body: answer.body) {
            case .success(let result):
                guard let current = library.trend(id: trendID) else { return .nothingToAnalyze }
                current.aiSummary = result.summary
                if current.categories.isEmpty { current.categories = result.categories.map { $0.rawValue } }
                current.aiAnalyzedAt = .now
                library.save()
                return .done(result)
            case .failure(let error):
                return .failed(message(for: error))
            }
        } catch {
            return .failed(String(localized: "Нет соединения с интернетом."))
        }
    }

    /// Checks the key with a request that costs nothing (the model list).
    static func verify(key: String, http: URLSessionHTTP) async -> String? {
        let headers = ["x-api-key": key.trimmingCharacters(in: .whitespacesAndNewlines), "anthropic-version": ClaudeAPI.apiVersion]
        guard let answer = try? await http.get(ClaudeAPI.modelsURL, headers: headers) else {
            return String(localized: "Нет соединения с интернетом.")
        }
        switch answer.status {
        case 200: return nil
        case 401: return message(for: .invalidKey)
        case 403: return message(for: .modelUnavailable)
        default: return String(localized: "Сервис ответил ошибкой. Попробуйте позже.")
        }
    }

    static func message(for error: ClaudeError) -> String {
        switch error {
        case .invalidKey: return String(localized: "Ключ API не подходит. Проверьте его в настройках.")
        case .billing: return String(localized: "На счёте API закончились средства.")
        case .modelUnavailable: return String(localized: "Эта модель недоступна для вашего ключа.")
        case .rateLimited: return String(localized: "Слишком много запросов. Попробуйте чуть позже.")
        case .overloaded: return String(localized: "Сервис перегружен. Попробуйте позже.")
        case .refused: return String(localized: "Модель отказалась анализировать эту публикацию.")
        case .badRequest(let text): return text
        case .unexpectedAnswer: return String(localized: "Не удалось прочитать ответ модели.")
        }
    }
}
