import SwiftUI
import SwiftData
import DuoCore

enum TrendFilter: String, CaseIterable, Identifiable {
    case all, toFilm, filmed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return String(localized: "Все")
        case .toFilm: return String(localized: "Не снято")
        case .filmed: return String(localized: "Снято")
        }
    }
}

struct TrendsView: View {
    @Binding var openTrendID: String?
    @Binding var showSettings: Bool

    @Environment(AppModel.self) private var model
    @Query(sort: \Trend.createdAt, order: .reverse) private var trends: [Trend]
    @Query(sort: \ItemCollection.name) private var collections: [ItemCollection]
    @State private var search = ""
    @State private var filter: TrendFilter = .all
    @State private var collectionID: String?
    @State private var path: [String] = []

    private let columns = [GridItem(.flexible(), spacing: DS.gridSpacing), GridItem(.flexible(), spacing: DS.gridSpacing)]

    private var visible: [Trend] {
        trends.filter { trend in
            switch filter {
            case .all: break
            case .toFilm: if trend.isFilmed { return false }
            case .filmed: if !trend.isFilmed { return false }
            }
            if let collectionID, !trend.collections.contains(where: { $0.id == collectionID }) { return false }
            return search.isEmpty || SearchMatcher.matches(query: search, in: trend.searchFields)
        }
    }

    /// The selected collection's atmosphere; the standard look otherwise.
    private var theme: CollectionTheme {
        guard let id = collectionID, let c = collections.first(where: { $0.id == id }) else { return .neutral }
        return model.library.theme(of: c)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if trends.isEmpty {
                    emptyLibrary
                } else {
                    ScrollView {
                        ChipRow {
                            ForEach(TrendFilter.allCases) { f in
                                Chip(title: f.title, isSelected: filter == f) { filter = f }
                            }
                            Divider().frame(height: 18)
                            CollectionChips(selectedID: $collectionID)
                        }
                        let items = visible
                        if items.isEmpty {
                            ContentUnavailableView("Ничего не найдено", systemImage: "magnifyingglass",
                                                   description: Text("Измените запрос или фильтр."))
                                .padding(.top, 40)
                        } else {
                            LazyVGrid(columns: columns, spacing: 18) {
                                ForEach(items) { trend in
                                    NavigationLink(value: trend.id) {
                                        TrendCard(trend: trend)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("trend-card")
                                    .accessibilityValue(Text(trend.imageName == nil ? "no-cover" : "cover"))
                                    .contextMenu { menu(for: trend) }
                                    .overlay(alignment: .topTrailing) { OpenOriginalButton(url: trend.url) }
                                }
                            }
                            .padding(.horizontal, DS.pagePadding)
                            .padding(.bottom, 24)
                        }
                    }
                    .searchable(text: $search, prompt: Text("Поиск"))
                }
            }
            .collectionTheme(theme)
            .navigationTitle("Тренды")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton(showSettings: $showSettings) }
                ToolbarItem(placement: .topBarTrailing) { AddButton() }
            }
            .navigationDestination(for: String.self) { id in
                TrendDetailView(trendID: id, theme: theme)
            }
        }
        .onChange(of: openTrendID) { _, id in
            if let id { path = [id]; openTrendID = nil }
        }
    }

    private var emptyLibrary: some View {
        ContentUnavailableView {
            Label("Здесь будут тренды", systemImage: "play.square.stack")
        } description: {
            Text("Скопируйте ссылку в TikTok, Instagram, Pinterest или YouTube и нажмите «+».")
        } actions: {
            Button("Добавить тренд") {
                model.incomingLink = nil
                model.showQuickAdd = true
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
        }
    }

    @ViewBuilder
    private func menu(for trend: Trend) -> some View {
        Button { openExternally(trend.url) } label: { Label("Открыть оригинал", systemImage: "arrow.up.right") }
        Button {
            trend.isFilmed.toggle()
            trend.filmedAt = trend.isFilmed ? .now : nil
            model.library.save()
        } label: {
            Label(trend.isFilmed ? "Вернуть в «Не снято»" : "Отметить как снятый", systemImage: trend.isFilmed ? "arrow.uturn.backward" : "checkmark.circle")
        }
        Button(role: .destructive) { model.library.delete(trend) } label: { Label("Удалить", systemImage: "trash") }
    }
}

/// Grid card: cover, short title, one or two categories. Nothing else.
struct TrendCard: View {
    let trend: Trend

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Color.clear
                .aspectRatio(DS.coverAspect, contentMode: .fit)
                .overlay { StoredImage(name: trend.imageName, placeholderSymbol: trend.platform.symbol) }
                .clipShape(RoundedRectangle(cornerRadius: DS.cardCorner, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    if trend.isFilmed {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(DS.accent, in: Circle())
                            .padding(8)
                            .accessibilityLabel(Text("Снято"))
                    }
                }
            Text(trend.displayTitle)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            let categories = trend.trendCategories.prefix(2).map { $0.title }
            if !categories.isEmpty {
                Text(categories.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Small round button in the corner of a card: straight to the original video, without opening the detail screen.
struct OpenOriginalButton: View {
    let url: URL?

    var body: some View {
        Button { openExternally(url) } label: {
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(.black.opacity(0.38), in: Circle())
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Открыть оригинал"))
        .accessibilityIdentifier("trend-open-original")
    }
}
