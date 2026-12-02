import UIKit
import SwiftUI
import UniformTypeIdentifiers
import DuoCore

/// Duo in the system Share menu. Takes the shared link (or text with a link), writes it durably into the shared
/// inbox (`ShareInbox`), says where it will go, and closes by itself. No network here: the preview is fetched by Duo
/// the next time it is opened, so a slow website never delays saving.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    private let state = ShareCardState()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let host = UIHostingController(rootView: ShareCard(state: state))
        host.view.backgroundColor = .clear
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
        if let folder = ShareInbox.folder() { ShareInbox.markExtensionRun(in: folder) }
        Task { @MainActor in await self.handle() }
    }

    @MainActor
    private func handle() async {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        guard let text = await SharedInput.firstLink(in: items), let url = LinkClassifier.firstURL(in: text) else {
            state.phase = .noLink
            finish(after: 1.6)
            return
        }
        guard let folder = ShareInbox.folder(), ShareInbox.add(url.absoluteString, to: folder) else {
            state.phase = .failed
            finish(after: 2.6)
            return
        }
        state.phase = .saved(SectionSuggester.suggest(for: LinkClassifier.classify(url)))
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        finish(after: 0.9)
    }

    private func finish(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
    }
}

/// Finds a link in whatever the sharing app sent: a URL item (TikTok, Safari, YouTube), plain text with a link
/// (Instagram, Pinterest, many shops), or the item's attributed text.
enum SharedInput {
    static func firstLink(in items: [NSExtensionItem]) async -> String? {
        let providers = items.flatMap { $0.attachments ?? [] }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let url = (try? await p.loadItem(forTypeIdentifier: UTType.url.identifier)) as? URL,
               url.scheme?.lowercased().hasPrefix("http") == true {
                return url.absoluteString
            }
        }
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let loaded = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier)
            let text = (loaded as? String) ?? (loaded as? Data).flatMap { String(data: $0, encoding: .utf8) }
            if let text, LinkClassifier.firstURL(in: text) != nil { return text }
        }
        for item in items {
            if let text = item.attributedContentText?.string, LinkClassifier.firstURL(in: text) != nil { return text }
        }
        return nil
    }
}

@MainActor
final class ShareCardState: ObservableObject {
    enum Phase: Equatable { case working, saved(SuggestedSection), noLink, failed }
    @Published var phase: Phase = .working
}

/// A small card at the bottom of the screen; the sharing app stays visible above it.
struct ShareCard: View {
    @ObservedObject var state: ShareCardState

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("share-card")
        }
    }

    @ViewBuilder private var icon: some View {
        switch state.phase {
        case .working: ProgressView()
        case .saved: Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.green)
        case .noLink, .failed: Image(systemName: "exclamationmark.circle.fill").font(.title).foregroundStyle(.orange)
        }
    }

    private var title: String {
        switch state.phase {
        case .working: return "Сохраняю…"
        case .saved: return "Сохранено в Duo"
        case .noLink: return "Ссылка не найдена"
        case .failed: return "Не удалось сохранить"
        }
    }

    private var subtitle: String? {
        switch state.phase {
        case .saved(.trends): return "Тренды · превью загрузится в Duo"
        case .saved(.wishlist): return "Wishlist · превью загрузится в Duo"
        case .saved(.ideas): return "Идеи · превью загрузится в Duo"
        case .noLink: return "В том, чем вы поделились, нет ссылки."
        case .failed: return "Нет доступа к общей папке Duo. Переустановите Duo через SideStore 0.7 или новее."
        default: return nil
        }
    }
}
