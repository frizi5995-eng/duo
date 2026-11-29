import SwiftUI
import SwiftData
import PhotosUI
import DuoCore

/// Everything about one wish. Only the title is required.
struct WishEditView: View {
    /// Re-renders the owner labels when the partner's name is changed in Settings.
    @AppStorage("partnerName") private var partnerName = ""
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Query private var matches: [WishItem]
    @State private var photoPick: PhotosPickerItem?
    @State private var confirmDelete = false
    @State private var isFetching = false
    @FocusState private var titleFocused: Bool

    init(wishID: String) {
        _matches = Query(filter: #Predicate<WishItem> { $0.id == wishID })
    }

    var body: some View {
        Group {
            if let wish = matches.first {
                form(wish)
            } else {
                ContentUnavailableView("Желание удалено", systemImage: "trash")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private func form(_ wish: WishItem) -> some View {
        @Bindable var wish = wish
        return Form {
            Section {
                if wish.imageName != nil {
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay { StoredImage(name: wish.imageName, full: true, placeholderSymbol: "gift") }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                }
                PhotosPicker(selection: $photoPick, matching: .images) {
                    Label(wish.imageName == nil ? "Добавить фото" : "Заменить фото", systemImage: "photo")
                }
            }

            Section {
                TextField("Название", text: $wish.title, axis: .vertical)
                    .lineLimit(1...3)
                    .focused($titleFocused)
                    .accessibilityIdentifier("wish-title")
                TextField("Цена", text: $wish.priceText)
                    .accessibilityIdentifier("wish-price")
                TextField("Размер, цвет", text: $wish.details)
                    .accessibilityIdentifier("wish-details")
            }

            Section {
                TextField("Ссылка", text: $wish.urlString)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("wish-url")
                if let url = wish.url, url.scheme?.hasPrefix("http") == true {
                    Button { openExternally(url) } label: { Label("Открыть в магазине", systemImage: "arrow.up.right") }
                    Button {
                        fetch(wish)
                    } label: {
                        if isFetching { ProgressView() } else { Label("Заполнить по ссылке", systemImage: "wand.and.stars") }
                    }
                    .disabled(isFetching)
                }
            }

            Section {
                Picker("Статус", selection: $wish.statusRaw) {
                    ForEach(WishStatus.allCases) { s in Text(s.title).tag(s.rawValue) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("wish-status")
                Picker("Приоритет", selection: $wish.priority) {
                    Text("Обычный").tag(0)
                    Text("Высокий").tag(1)
                    Text("Мечта").tag(2)
                }
                Picker("Чьё желание", selection: $wish.ownerRaw) {
                    ForEach(WishOwner.allCases) { o in Text(o.title).tag(o.rawValue) }
                }
                .id(partnerName)
            }

            Section {
                TextField("Личная заметка", text: $wish.note, axis: .vertical)
                    .lineLimit(2...8)
                    .accessibilityIdentifier("wish-note")
            } footer: {
                Text("Заметка, статус и приоритет остаются только у вас: в экспорт они не попадают.")
            }

            Section {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Удалить желание", systemImage: "trash") }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(wish.title.isEmpty ? String(localized: "Новое желание") : wish.title)
        .confirmationDialog("Удалить это желание?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                model.library.delete(wish)
                dismiss()
            }
        }
        .onAppear { if wish.title.isEmpty { titleFocused = true } }
        .onDisappear { commit(id: wish.id) }
        .onChange(of: photoPick) { _, item in
            guard let item else { return }
            let id = wish.id
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let name = await model.library.importImage(data),
                      let current = model.library.wish(id: id) else { return }
                model.media.delete(current.imageName)
                current.imageName = name
                model.library.save()
                photoPick = nil
            }
        }
    }

    private func fetch(_ wish: WishItem) {
        let id = wish.id
        commit(id: id)
        isFetching = true
        Task {
            await model.library.refreshWish(id: id, force: true)
            isFetching = false
        }
    }

    /// Keeps the duplicate key in step with a link that was typed or changed by hand.
    private func commit(id: String) {
        guard let wish = model.library.wish(id: id) else { return }
        let trimmed = wish.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = LinkClassifier.firstURL(in: trimmed) {
            let link = LinkClassifier.classify(url)
            wish.urlString = link.url.absoluteString
            wish.canonicalKey = link.canonicalKey
        } else {
            wish.urlString = ""
            wish.canonicalKey = ""
        }
        model.library.save()
    }
}
