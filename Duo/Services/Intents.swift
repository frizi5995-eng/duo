import AppIntents
import Foundation
import DuoCore

/// "Сохранить в Duo" for the Shortcuts app. A shortcut with this single action and "Show in Share Sheet" switched on
/// appears in every app's Share menu (TikTok → Поделиться → Ещё → the shortcut). It is a shortcut, not a native share
/// extension: iOS lists it under Shortcuts in the Share menu.
struct SaveLinkIntent: AppIntent {
    static var title: LocalizedStringResource = "Сохранить в Duo"
    static var description = IntentDescription("Сохраняет ссылку в Duo. Раздел выбирается автоматически: видео — в тренды, товары — в wishlist, остальное — в идеи.")
    static var openAppWhenRun: Bool = false

    /// Filled automatically with what was shared (the shortcut's input), so the shortcut needs no variables.
    @Parameter(title: "Ссылка", inputConnectionBehavior: .connectToPreviousIntentResult)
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
        // The preview is fetched now, but the user waits at most a few seconds. If it is not done by then, the fetch
        // goes on while iOS keeps Duo running, and otherwise on the next launch (the item stays marked as pending).
        let fetch = Task { @MainActor in
            switch section {
            case .trends: await library.refreshTrend(id: result.itemID)
            case .wishlist: await library.refreshWish(id: result.itemID)
            case .ideas: await library.refreshIdea(id: result.itemID)
            }
        }
        await FirstToFinish.wait(for: fetch, atMost: 4)
        let message: String
        switch section {
        case .trends: message = String(localized: "Сохранено в тренды.")
        case .wishlist: message = String(localized: "Сохранено в wishlist.")
        case .ideas: message = String(localized: "Сохранено в идеи.")
        }
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

/// Waits for a task, but never longer than a deadline.
///
/// A task group is not usable for this: `withTaskGroup` returns only after *all* its children finished, and a child
/// awaiting another task's value does not stop when cancelled. Here two independent tasks race to resume one
/// continuation; whichever comes second is ignored, and the awaited task itself keeps running.
enum FirstToFinish {
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// Returns true if the task finished in time.
    @discardableResult
    static func wait(for task: Task<Void, Never>, atMost seconds: Double) async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = Once()
            Task {
                await task.value
                if once.claim() { continuation.resume(returning: true) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.claim() { continuation.resume(returning: false) }
            }
        }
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
