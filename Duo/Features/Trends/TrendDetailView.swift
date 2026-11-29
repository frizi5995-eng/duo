import SwiftUI
import SwiftData
import PhotosUI
import AVKit
import UniformTypeIdentifiers
import DuoCore

/// A video chosen in the photo picker, received as a file (not as bytes in memory).
struct PickedVideo: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // The system's file is temporary; keep our own copy until it is moved into the media store.
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

/// Plays the couple's own video. The player is created once and paused when the screen goes away.
private struct AttachmentVideo: View {
    let url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear { if player == nil { player = AVPlayer(url: url) } }
            .onDisappear { player?.pause() }
    }
}

struct TrendDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Trend]
    @State private var showCollections = false
    @State private var showEdit = false
    @State private var confirmDelete = false
    @State private var attachmentPick: PhotosPickerItem?
    @State private var isRefreshing = false
    @FocusState private var noteFocused: Bool
    /// Atmosphere of the collection the trend was opened from.
    let theme: CollectionTheme

    init(trendID: String, theme: CollectionTheme = .neutral) {
        _matches = Query(filter: #Predicate<Trend> { $0.id == trendID })
        self.theme = theme
    }

    var body: some View {
        Group {
            if let trend = matches.first {
                content(trend)
            } else {
                ContentUnavailableView("Тренд удалён", systemImage: "trash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ trend: Trend) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                cover(trend)
                header(trend)
                if trend.isUnavailable { unavailableNote }
                essence(trend)
                details(trend)
                note(trend)
                tags(trend)
                filmed(trend)
            }
            .padding(.horizontal, DS.pagePadding)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .collectionTheme(theme, showsMotif: false)
        .onDisappear { model.library.save() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { noteFocused = false }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("keyboard-done")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { showEdit = true } label: { Label("Изменить", systemImage: "pencil") }
                    Button { refresh(trend) } label: { Label("Обновить данные", systemImage: "arrow.clockwise") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityIdentifier("trend-menu")
            }
        }
        .sheet(isPresented: $showCollections) {
            CollectionPickerSheet(title: "Коллекции",
                                  isMember: { c in trend.collections.contains(where: { $0.id == c.id }) },
                                  toggle: { model.library.toggle($0, for: trend) })
        }
        .sheet(isPresented: $showEdit) { TrendEditSheet(trend: trend) }
        .confirmationDialog("Удалить этот тренд?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                model.library.delete(trend)
                dismiss()
            }
        }
        .onChange(of: attachmentPick) { _, item in
            guard let item else { return }
            Task { await attach(item, to: trend.id) }
        }
    }

    // MARK: Blocks

    private func cover(_ trend: Trend) -> some View {
        Color.clear
            .aspectRatio(4.0 / 5.0, contentMode: .fit)
            .overlay { StoredImage(name: trend.imageName, full: true, placeholderSymbol: trend.platform.symbol) }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .bottomTrailing) {
                if trend.metadataFetchedAt == nil {
                    Label("Превью загрузится при подключении", systemImage: "icloud.slash")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.regularMaterial, in: Capsule())
                        .padding(10)
                }
            }
            .padding(.top, 8)
    }

    private func header(_ trend: Trend) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(trend.displayTitle)
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("trend-title")
                HStack(spacing: 6) {
                    Image(systemName: trend.platform.symbol)
                    Text(trend.author.isEmpty ? trend.platform.displayName : "\(trend.platform.displayName) · \(trend.author)")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Button { openExternally(trend.url) } label: {
                Label("Открыть оригинал", systemImage: "arrow.up.right")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("trend-open-original-large")
        }
    }

    private var unavailableNote: some View {
        Label("Публикация недоступна: она удалена или скрыта автором.", systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func essence(_ trend: Trend) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockTitle(title: "Суть")
            if trend.essence.isEmpty {
                Text(trend.metadataFetchedAt == nil
                     ? "Описание появится, когда будет интернет. Его можно добавить и вручную через «Изменить»."
                     : "Описание получить не удалось. Его можно добавить вручную через «Изменить».")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Text(trend.essence)
                    .font(.callout)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("trend-essence")
            }
        }
    }

    /// Facts the platform states publicly: music, length, place, hashtags. Shown only when present.
    @ViewBuilder
    private func details(_ trend: Trend) -> some View {
        let facts: [(String, String)] = [
            trend.musicTitle.map { ("music.note", $0) },
            trend.durationSeconds.map { ("clock", Self.duration($0)) },
            trend.placeName.map { ("mappin.and.ellipse", $0) },
        ].compactMap { $0 }
        if !facts.isEmpty || !trend.tags.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(facts, id: \.1) { fact in
                    Label(fact.1, systemImage: fact.0)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if !trend.tags.isEmpty {
                    Text(trend.tags.prefix(12).map { "#" + $0 }.joined(separator: " "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("trend-hashtags")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func duration(_ seconds: Int) -> String {
        seconds < 60 ? String(localized: "\(seconds) с") : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func note(_ trend: Trend) -> some View {
        @Bindable var trend = trend
        return VStack(alignment: .leading, spacing: 8) {
            BlockTitle(title: "Заметка")
            TextField("Личная заметка", text: $trend.note, axis: .vertical)
                .lineLimit(1...8)
                .focused($noteFocused)
                .padding(12)
                .background(DS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityIdentifier("trend-note")
        }
    }

    private func tags(_ trend: Trend) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockTitle(title: "Коллекции")
            FlowLayout(spacing: 8) {
                ForEach(trend.collections.sorted(by: { $0.name < $1.name })) { collection in
                    Tag(title: collection.name, symbol: "folder")
                }
                Button { showCollections = true } label: {
                    Tag(title: String(localized: "Выбрать"), symbol: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(theme.accent)
                .accessibilityIdentifier("trend-collections")
            }
            suggestions(trend)
            if !trend.trendCategories.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(trend.trendCategories, id: \.self) { category in
                        Tag(title: category.title)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    /// "Подходит к «Зима»" — collections the trend fits but is not in. One tap adds, × hides the suggestion.
    @ViewBuilder
    private func suggestions(_ trend: Trend) -> some View {
        let byID = Dictionary(uniqueKeysWithValues: model.library.allCollections().map { ($0.id, $0) })
        let suggested = model.library.collectionMatches(for: trend).prefix(2).compactMap { byID[$0.id] }
        if !suggested.isEmpty {
            FlowLayout(spacing: 8) {
                ForEach(suggested) { collection in
                    HStack(spacing: 6) {
                        Button {
                            model.library.toggle(collection, for: trend)
                            Haptics.light()
                        } label: {
                            Label(String(localized: "В «\(collection.name)»"), systemImage: "plus")
                                .font(.footnote.weight(.medium))
                        }
                        .accessibilityIdentifier("trend-suggestion")
                        Button {
                            model.library.dismissSuggestion(collection, for: trend)
                        } label: {
                            Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                        .accessibilityLabel(Text("Не предлагать"))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .overlay(Capsule().strokeBorder(theme.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                    .foregroundStyle(theme.accent)
                }
            }
        }
    }

    private func filmed(_ trend: Trend) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { trend.isFilmed }, set: { value in
                trend.isFilmed = value
                trend.filmedAt = value ? .now : nil
                model.library.save()
                if value { Haptics.success() }
            })) {
                Label("Мы это сняли", systemImage: "checkmark.circle")
                    .font(.body.weight(.medium))
            }
            .accessibilityIdentifier("trend-filmed")

            if trend.isFilmed {
                if let name = trend.attachmentName {
                    attachment(name: name, isVideo: trend.attachmentIsVideo)
                    Button(role: .destructive) {
                        model.media.delete(name)
                        trend.attachmentName = nil
                        model.library.save()
                    } label: { Label("Убрать вложение", systemImage: "xmark.circle") }
                    .font(.subheadline)
                } else {
                    PhotosPicker(selection: $attachmentPick, matching: .any(of: [.images, .videos])) {
                        Label("Прикрепить наше фото или видео", systemImage: "paperclip")
                            .font(.subheadline.weight(.medium))
                    }
                }
            }
        }
        .padding(14)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func attachment(name: String, isVideo: Bool) -> some View {
        if isVideo {
            AttachmentVideo(url: model.media.url(for: name))
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .frame(maxHeight: 420)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else {
            StoredImage(name: name, full: true)
                .aspectRatio(4.0 / 5.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: Actions

    private func refresh(_ trend: Trend) {
        let id = trend.id
        Task { await model.library.refreshTrend(id: id, force: true) }
    }

    private func attach(_ item: PhotosPickerItem, to trendID: String) async {
        defer { attachmentPick = nil }
        let isVideo = item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) || $0.conforms(to: .video) })
        let name: String?
        if isVideo {
            guard let video = try? await item.loadTransferable(type: PickedVideo.self) else { return }
            let media = model.media
            name = await Task.detached(priority: .userInitiated) { () -> String? in
                defer { try? FileManager.default.removeItem(at: video.url) }
                return media.saveVideo(from: video.url)
            }.value
        } else {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return }
            name = await model.library.importImage(data)
        }
        guard let name, let trend = model.library.trend(id: trendID) else { return }
        model.media.delete(trend.attachmentName)
        trend.attachmentName = name
        trend.attachmentIsVideo = isVideo
        model.library.save()
    }
}

/// Manual corrections: title, description, cover, categories.
struct TrendEditSheet: View {
    @Bindable var trend: Trend
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var coverPick: PhotosPickerItem?

    var body: some View {
        NavigationStack {
            Form {
                Section("Название") {
                    TextField("Название", text: Binding(get: { trend.title }, set: { trend.title = $0; trend.markEdited(.title) }), axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("trend-edit-title")
                }
                Section("Описание") {
                    TextField("О чём этот тренд", text: Binding(get: { trend.summary }, set: { trend.summary = $0; trend.markEdited(.summary) }), axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("trend-edit-summary")
                }
                Section("Обложка") {
                    HStack(spacing: 14) {
                        ThumbImage(name: trend.imageName, size: 64, symbol: trend.platform.symbol)
                        PhotosPicker(selection: $coverPick, matching: .images) {
                            Text("Выбрать из фото")
                        }
                    }
                }
                Section("Категории") {
                    ForEach(TrendCategory.allCases, id: \.self) { category in
                        Button {
                            toggle(category)
                        } label: {
                            HStack {
                                Text(category.title).foregroundStyle(.primary)
                                Spacer()
                                if trend.categories.contains(category.rawValue) {
                                    Image(systemName: "checkmark").foregroundStyle(DS.accent)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Изменить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        model.library.save()
                        dismiss()
                    }
                    .accessibilityIdentifier("trend-edit-done")
                }
            }
            .onChange(of: coverPick) { _, item in
                guard let item else { return }
                let id = trend.id
                Task {
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let name = await model.library.importImage(data),
                          let current = model.library.trend(id: id) else { return }
                    model.media.delete(current.imageName)
                    current.imageName = name
                    current.markEdited(.image)
                    model.library.save()
                    coverPick = nil
                }
            }
        }
    }

    private func toggle(_ category: TrendCategory) {
        if let i = trend.categories.firstIndex(of: category.rawValue) { trend.categories.remove(at: i) }
        else { trend.categories.append(category.rawValue) }
        trend.markEdited(.categories)
    }
}
