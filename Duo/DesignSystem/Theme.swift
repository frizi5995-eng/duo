import SwiftUI
import UIKit

/// Design tokens. System colours and SF Pro throughout; the only brand colour is the warm accent from the asset catalog.
enum DS {
    static let pagePadding: CGFloat = 16
    static let gridSpacing: CGFloat = 12
    static let cardCorner: CGFloat = 18
    static let thumbCorner: CGFloat = 12
    /// Trend covers are vertical videos; 9:14 keeps two columns comfortable on a 6.1" screen.
    static let coverAspect: CGFloat = 9.0 / 14.0

    /// The warm accent (asset catalog, with a lighter dark-mode variant). Applied as the app tint explicitly,
    /// so it never depends on when the system resolves the global accent colour.
    static let accent = Color("AccentColor")

    static var page: Color { Color(.systemBackground) }
    static var groupedPage: Color { Color(.systemGroupedBackground) }
    static var surface: Color { Color(.secondarySystemBackground) }
    static var placeholder: Color { Color(.tertiarySystemFill) }
    static var hairline: Color { Color(.separator).opacity(0.5) }
}

/// A picture from the media store. Loads the small version for lists, the full one for detail screens,
/// always off the main thread, and shows a quiet placeholder meanwhile.
struct StoredImage: View {
    let name: String?
    var full: Bool = false
    var placeholderSymbol: String = "photo"

    @State private var image: UIImage?
    @State private var loadedName: String?

    var body: some View {
        ZStack {
            DS.placeholder
            if let image, loadedName == name {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: placeholderSymbol)
                    .font(.title3)
                    .foregroundStyle(.tertiary)
            }
        }
        .task(id: name) { await load() }
    }

    private func load() async {
        guard let name, !name.isEmpty else { image = nil; loadedName = nil; return }
        if !full, let cached = MediaStore.shared.cachedThumbnail(for: name) {
            image = cached; loadedName = name
            return
        }
        let loaded = full ? await MediaStore.shared.fullImage(for: name) : await MediaStore.shared.thumbnail(for: name)
        guard !Task.isCancelled else { return }
        image = loaded
        loadedName = name
    }
}

/// Small rounded square picture used in list rows.
struct ThumbImage: View {
    let name: String?
    var size: CGFloat = 60
    var symbol: String = "photo"

    var body: some View {
        StoredImage(name: name, placeholderSymbol: symbol)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: DS.thumbCorner, style: .continuous))
    }
}

/// Filter pill. Selected = filled with the accent, otherwise a quiet grey capsule.
struct Chip: View {
    let title: String
    var symbol: String? = nil
    let isSelected: Bool
    let action: () -> Void
    /// Follows the current collection theme (DS.accent otherwise).
    @Environment(\.duoAccent) private var accent

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).font(.caption.weight(.semibold)) }
                Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .background(isSelected ? accent : Color(.secondarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Horizontal row of chips that scrolls when it does not fit.
struct ChipRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) { content }
                .padding(.horizontal, DS.pagePadding)
                .padding(.vertical, 8)
        }
    }
}

/// Non-interactive label pill (categories, collections on a detail screen).
struct Tag: View {
    let title: String
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.semibold)) }
            Text(title).font(.footnote.weight(.medium))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemFill), in: Capsule())
    }
}

/// Wrapping layout for tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Section title inside scrolling detail screens.
struct BlockTitle: View {
    let title: LocalizedStringKey
    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Brief confirmation at the top of the screen.
struct NoticeBanner: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("notice")
    }
}

@MainActor
enum Haptics {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

extension View {
    /// Opens a link in the app that owns it (TikTok, Instagram, …) or in Safari.
    func openExternally(_ url: URL?) {
        guard let url else { return }
        UIApplication.shared.open(url)
    }
}
