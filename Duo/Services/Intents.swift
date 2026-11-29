import AppIntents
import Foundation
import DuoCore

/// "Сохранить в Duo" for the Shortcuts app. A shortcut with this action and "Show in Share Sheet" switched on
/// lets you save straight from TikTok, Instagram or Safari — without an app extension, which a sideloaded app
/// signed with a free Apple ID would have to register separately.
struct SaveLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "Сохранить в Duo"
    static var description = IntentDescription("Сохраняет ссылку в Duo. Раздел выбирается автоматически: видео — в тренды, товары — в wishlist, остальное — в идеи.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Ссылка")
    var link: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let url = LinkClassifier.firstURL(in: link) else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "В тексте нет ссылки.")))
        }
        guard AppModel.shared.storeFailure == nil else {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "Duo не может открыть свои данные. Откройте приложение.")))
        }
        let library = AppModel.shared.library
        let classified = LinkClassifier.classify(url)
        let section = AppSection(SectionSuggester.suggest(for: classified))
        // The link is written to the store first; the confirmation is only shown after that write.
        let result = library.saveLink(url, to: section, fetch: false)
        if result.isDuplicate {
            return .result(dialog: IntentDialog(stringLiteral: String(localized: "Уже сохранено в Duo.")))
        }
        // The preview is fetched now, but the user is not kept waiting: after a few seconds the confirmation appears
        // anyway and the fetch goes on while the system lets it, or on the next launch of Duo.
        let fetch = Task { @MainActor in
            switch section {
            case .trends: await library.refreshTrend(id: result.itemID)
            case .wishlist: await library.refreshWish(id: result.itemID)
            case .ideas: await library.refreshIdea(id: result.itemID)
            }
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await fetch.value }
            group.addTask { try? await Task.sleep(nanoseconds: 4_000_000_000) }
            await group.next()
            group.cancelAll()
        }
        let message: String
        switch section {
        case .trends: message = String(localized: "Сохранено в тренды.")
        case .wishlist: message = String(localized: "Сохранено в wishlist.")
        case .ideas: message = String(localized: "Сохранено в идеи.")
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

struct DuoShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SaveLinkIntent(),
            phrases: [
                "Сохранить ссылку в \(.applicationName)",
                "Save a link to \(.applicationName)",
            ],
            shortTitle: "Сохранить ссылку",
            systemImageName: "plus.circle"
        )
    }
}
