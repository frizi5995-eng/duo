import SwiftUI
import SwiftData
import PhotosUI
import DuoCore

enum IdeaFilter: String, CaseIterable, Identifiable {
    case todo, done, all
    var id: String { rawValue }

    var title: String {
        switch self {
        case .todo: return String(localized: "Хотим")
        case .done: return String(localized: "Сделано")
        case .all: return String(localized: "Все")
        }
    }
}

struct IdeasView: View {
    @Binding var showSettings: Bool

    @Environment(AppModel.self) private var model
    @Query(sort: \Idea.createdAt, order: .reverse) private var ideas: [Idea]
    @Query(sort: \ItemCollection.name) private var collections: [ItemCollection]
    @State private var search = ""
    @State private var filter: IdeaFilter = .todo
    @State private var collectionID: String?
    @State private var path: [String] = []
    @State private var randomIdeaID: String?

    private var visible: [Idea] {
        ideas.filter { idea in
            switch filter {
            case .todo: if idea.isDone { return false }
            case .done: if !idea.isDone { return false }
            case .all: break
            }
            if let collectionID, !idea.collections.contains(where: { $0.id == collectionID }) { return false }
            return search.isEmpty || SearchMatcher.matches(query: search, in: idea.searchFields)
        }
    }

    /// Ideas the random pick chooses from: not done yet, within the selected collection.
    private var randomPool: [Idea] {
        ideas.filter { idea in
            !idea.isDone && (collectionID == nil || idea.collections.contains(where: { $0.id == collectionID }))
        }
    }

    private var theme: CollectionTheme {
        guard let id = collectionID, let c = collections.first(where: { $0.id == id }) else { return .neutral }
        return model.library.theme(of: c)
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ChipRow {
                    ForEach(IdeaFilter.allCases) { f in
                        Chip(title: f.title, isSelected: filter == f) { filter = f }
                    }
                    Divider().frame(height: 18)
                    CollectionChips(selectedID: $collectionID)
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                let items = visible
                if items.isEmpty {
                    emptyState.listRowSeparator(.hidden).listRowBackground(Color.clear)
                } else {
                    ForEach(items) { idea in
                        IdeaRow(idea: idea, open: { path.append(idea.id) }, toggleDone: { toggleDone(idea) })
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { model.library.delete(idea) } label: { Label("Удалить", systemImage: "trash") }
                            }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(theme == .neutral ? .automatic : .hidden)
            .collectionTheme(theme)
            .searchable(text: $search, prompt: Text("Поиск"))
            .navigationTitle("Идеи")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton(showSettings: $showSettings) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { pickRandom() } label: { Image(systemName: "dice") }
                        .disabled(randomPool.isEmpty)
                        .accessibilityLabel(Text("Случайная идея"))
                        .accessibilityIdentifier("idea-random")
                    AddButton()
                }
            }
            .navigationDestination(for: String.self) { id in
                IdeaEditView(ideaID: id, theme: theme)
            }
            .sheet(isPresented: Binding(get: { randomIdeaID != nil }, set: { if !$0 { randomIdeaID = nil } })) {
                if let id = randomIdeaID, let idea = ideas.first(where: { $0.id == id }) {
                    RandomIdeaSheet(idea: idea, another: pickRandom) {
                        randomIdeaID = nil
                        path = [idea.id]
                    }
                    .presentationDetents([.height(250)])
                    .presentationDragIndicator(.visible)
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(ideas.isEmpty ? "Здесь будут идеи" : "Ничего не найдено", systemImage: "lightbulb")
        } description: {
            Text(ideas.isEmpty ? "Место, фильм, ресторан, поездка — всё, что хочется сделать вместе." : "В этом списке пока нет подходящих идей.")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private func toggleDone(_ idea: Idea) {
        idea.isDone.toggle()
        idea.doneAt = idea.isDone ? .now : nil
        model.library.save()
        if idea.isDone { Haptics.success() } else { Haptics.light() }
    }

    private func pickRandom() {
        let pool = randomPool
        guard !pool.isEmpty else { return }
        // "Another one" should really be another one whenever there is a choice.
        let candidates = pool.count > 1 ? pool.filter { $0.id != randomIdeaID } : pool
        randomIdeaID = candidates.randomElement()?.id
        Haptics.light()
    }
}

struct IdeaRow: View {
    let idea: Idea
    let open: () -> Void
    let toggleDone: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: toggleDone) {
                Image(systemName: idea.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(idea.isDone ? DS.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(idea.isDone ? "Вернуть в список" : "Отметить выполненной"))
            .accessibilityIdentifier("idea-done")

            Button(action: open) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(idea.title.isEmpty ? String(localized: "Без названия") : idea.title)
                            .font(.body.weight(.medium))
                            .strikethrough(idea.isDone, color: .secondary)
                            .foregroundStyle(idea.isDone ? .secondary : .primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !idea.collections.isEmpty {
                            Text(idea.collections.map { $0.name }.sorted().joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    if idea.imageName != nil { ThumbImage(name: idea.imageName, size: 48, symbol: "lightbulb") }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("idea-row")
    }
}

/// "What shall we do?" — one random idea that is not done yet.
struct RandomIdeaSheet: View {
    let idea: Idea
    let another: () -> Void
    let open: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Text("Случайная идея")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.top, 26)
            HStack(spacing: 14) {
                if idea.imageName != nil { ThumbImage(name: idea.imageName, size: 72, symbol: "lightbulb") }
                Text(idea.title.isEmpty ? String(localized: "Без названия") : idea.title)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(idea.imageName == nil ? .center : .leading)
                    .accessibilityIdentifier("random-idea-title")
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                Button(action: another) {
                    Label("Ещё одну", systemImage: "dice").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("random-another")
                Button(action: open) {
                    Text("Открыть").frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
            .buttonBorderShape(.capsule)
            .font(.headline)
            .padding(.horizontal, DS.pagePadding)
            .padding(.bottom, 12)
        }
    }
}

struct IdeaEditView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [Idea]
    @State private var photoPick: PhotosPickerItem?
    @State private var showCollections = false
    @State private var confirmDelete = false
    @FocusState private var titleFocused: Bool
    let theme: CollectionTheme

    init(ideaID: String, theme: CollectionTheme = .neutral) {
        _matches = Query(filter: #Predicate<Idea> { $0.id == ideaID })
        self.theme = theme
    }

    var body: some View {
        Group {
            if let idea = matches.first {
                form(idea)
            } else {
                ContentUnavailableView("Идея удалена", systemImage: "trash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func form(_ idea: Idea) -> some View {
        @Bindable var idea = idea
        return Form {
            Section {
                if idea.imageName != nil {
                    Color.clear
                        .aspectRatio(4.0 / 3.0, contentMode: .fit)
                        .overlay { StoredImage(name: idea.imageName, full: true, placeholderSymbol: "lightbulb") }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }
                PhotosPicker(selection: $photoPick, matching: .images) {
                    Label(idea.imageName == nil ? "Добавить фото" : "Заменить фото", systemImage: "photo")
                }
            }
            Section {
                TextField("Название", text: Binding(get: { idea.title }, set: { idea.title = $0; idea.markEdited(.title) }), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($titleFocused)
                    .accessibilityIdentifier("idea-title")
                TextField("Описание", text: Binding(get: { idea.details }, set: { idea.details = $0; idea.markEdited(.summary) }), axis: .vertical)
                    .lineLimit(2...10)
                    .accessibilityIdentifier("idea-details")
            }
            Section {
                TextField("Ссылка", text: $idea.urlString)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let url = idea.url, url.scheme?.hasPrefix("http") == true {
                    Button { openExternally(url) } label: { Label("Открыть ссылку", systemImage: "arrow.up.right") }
                }
            }
            Section {
                Button { showCollections = true } label: {
                    HStack {
                        Label("Коллекции", systemImage: "folder").foregroundStyle(.primary)
                        Spacer()
                        Text(idea.collections.isEmpty ? String(localized: "Нет") : idea.collections.map { $0.name }.sorted().joined(separator: ", "))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .accessibilityIdentifier("idea-collections")
                Toggle(isOn: Binding(get: { idea.isDone }, set: { value in
                    idea.isDone = value
                    idea.doneAt = value ? .now : nil
                })) {
                    Label("Сделано", systemImage: "checkmark.circle")
                }
            }
            Section {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить идею", systemImage: "trash") }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollContentBackground(theme == .neutral ? .automatic : .hidden)
        .collectionTheme(theme, showsMotif: false, grouped: true)
        .navigationTitle(idea.title.isEmpty ? String(localized: "Новая идея") : idea.title)
        .sheet(isPresented: $showCollections) {
            CollectionPickerSheet(title: "Коллекции",
                                  isMember: { c in idea.collections.contains(where: { $0.id == c.id }) },
                                  toggle: { model.library.toggle($0, for: idea) })
        }
        .confirmationDialog("Удалить эту идею?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                model.library.delete(idea)
                dismiss()
            }
        }
        .onAppear { if idea.title.isEmpty { titleFocused = true } }
        .onDisappear { commit(id: idea.id) }
        .onChange(of: photoPick) { _, item in
            guard let item else { return }
            let id = idea.id
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let name = await model.library.importImage(data),
                      let current = model.library.idea(id: id) else { return }
                model.media.delete(current.imageName)
                current.imageName = name
                current.markEdited(.image)
                model.library.save()
                photoPick = nil
            }
        }
    }

    private func commit(id: String) {
        guard let idea = model.library.idea(id: id) else { return }
        let trimmed = idea.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = LinkClassifier.firstURL(in: trimmed) {
            let link = LinkClassifier.classify(url)
            idea.urlString = link.url.absoluteString
            idea.canonicalKey = link.canonicalKey
        } else {
            idea.urlString = ""
            idea.canonicalKey = ""
        }
        model.library.save()
    }
}
