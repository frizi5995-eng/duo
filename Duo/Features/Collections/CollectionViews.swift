import SwiftUI
import SwiftData
import DuoCore

/// Filter chips for collections with everything needed to manage them in place:
/// tap to filter, long-press to rename or delete, "+" to create.
struct CollectionChips: View {
    @Binding var selectedID: String?
    @Environment(AppModel.self) private var model
    @Query(sort: \ItemCollection.name) private var collections: [ItemCollection]
    @State private var editor: CollectionNameEditor.Mode?
    @State private var themeFor: ItemCollection?

    var body: some View {
        Group {
            ForEach(collections) { collection in
                Chip(title: collection.name, symbol: "folder", isSelected: selectedID == collection.id) {
                    selectedID = selectedID == collection.id ? nil : collection.id
                }
                .contextMenu {
                    Button { editor = .rename(collection) } label: { Label("Переименовать", systemImage: "pencil") }
                    Button { themeFor = collection } label: { Label("Тема", systemImage: "paintpalette") }
                    Button(role: .destructive) { delete(collection) } label: { Label("Удалить коллекцию", systemImage: "trash") }
                }
                .accessibilityIdentifier("collection-chip")
            }
            Button { editor = .create } label: {
                Image(systemName: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Color(.secondarySystemFill), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Новая коллекция"))
            .accessibilityIdentifier("collection-add")
        }
        .modifier(CollectionNameEditor(mode: $editor) { created in selectedID = created.id })
        .sheet(item: $themeFor) { collection in
            CollectionThemeSheet(collection: collection)
        }
    }

    private func delete(_ collection: ItemCollection) {
        if selectedID == collection.id { selectedID = nil }
        model.library.delete(collection)
    }
}

/// Theme picker for one collection. "Автоматически" shows what the name and content suggest right now.
struct CollectionThemeSheet: View {
    let collection: ItemCollection
    @Environment(AppModel.self) private var model

    var body: some View {
        let automatic: CollectionTheme = {
            let items = collection.trends.prefix(40).map(\.classifierInput) + collection.ideas.prefix(20).map(\.classifierInput)
            return ThemeDetector.theme(name: collection.name, itemTexts: Array(items))
        }()
        ThemePickerSheet(title: String(localized: "Тема «\(collection.name)»"), current: collection.chosenTheme, automatic: automatic) { theme in
            model.library.setTheme(theme, for: collection)
        }
    }
}

/// Alert with a text field for creating or renaming a collection.
struct CollectionNameEditor: ViewModifier {
    enum Mode: Identifiable {
        case create
        case rename(ItemCollection)
        var id: String {
            switch self {
            case .create: return "create"
            case .rename(let c): return c.id
            }
        }
    }

    @Binding var mode: Mode?
    var onCreated: (ItemCollection) -> Void = { _ in }
    @Environment(AppModel.self) private var model
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: Binding(get: { mode != nil }, set: { if !$0 { mode = nil } })) {
                TextField("Название", text: $name)
                    .textInputAutocapitalization(.sentences)
                Button("Отмена", role: .cancel) { mode = nil }
                Button("Сохранить") { commit() }
            }
            .onChange(of: mode?.id) { _, _ in
                if case .rename(let collection) = mode { name = collection.name } else { name = "" }
            }
    }

    private var title: LocalizedStringKey {
        if case .rename = mode { return "Переименовать коллекцию" }
        return "Новая коллекция"
    }

    private func commit() {
        switch mode {
        case .create:
            if let created = model.library.collection(named: name) { onCreated(created) }
        case .rename(let collection):
            if !model.library.rename(collection, to: name) {
                model.show(notice: String(localized: "Коллекция с таким названием уже есть"))
            }
        case nil:
            break
        }
        mode = nil
    }
}

/// Sheet for choosing the collections of one item (a trend or an idea).
struct CollectionPickerSheet: View {
    let title: LocalizedStringKey
    let isMember: (ItemCollection) -> Bool
    let toggle: (ItemCollection) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ItemCollection.name) private var collections: [ItemCollection]
    @State private var newName = ""
    @State private var editor: CollectionNameEditor.Mode?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Новая коллекция", text: $newName)
                            .textInputAutocapitalization(.sentences)
                            .submitLabel(.done)
                            .onSubmit(create)
                            .accessibilityIdentifier("collection-new-field")
                        if !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                            Button("Добавить", action: create)
                                .font(.subheadline.weight(.semibold))
                                .accessibilityIdentifier("collection-new-add")
                        }
                    }
                }
                Section {
                    ForEach(collections) { collection in
                        Button {
                            toggle(collection)
                            Haptics.light()
                        } label: {
                            HStack {
                                Text(collection.name).foregroundStyle(.primary)
                                Spacer()
                                if isMember(collection) {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(DS.accent)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) { model.library.delete(collection) } label: { Label("Удалить", systemImage: "trash") }
                            Button { editor = .rename(collection) } label: { Label("Переименовать", systemImage: "pencil") }
                        }
                    }
                } footer: {
                    if collections.isEmpty {
                        Text("Коллекции объединяют тренды и идеи: например, «Италия 2026» или «Зима».")
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }.accessibilityIdentifier("collections-done")
                }
            }
            .modifier(CollectionNameEditor(mode: $editor))
        }
        .presentationDetents([.medium, .large])
    }

    private func create() {
        guard let created = model.library.collection(named: newName) else { return }
        if !isMember(created) { toggle(created) }
        newName = ""
    }
}
