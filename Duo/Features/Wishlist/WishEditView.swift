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
    @State private var isRefreshingPrice = false
    @FocusState private var titleFocused: Bool
    let theme: CollectionTheme

    init(wishID: String, theme: CollectionTheme = .neutral) {
        _matches = Query(filter: #Predicate<WishItem> { $0.id == wishID })
        self.theme = theme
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
                if !wish.extraImages.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(wish.extraImages, id: \.self) { url in
                                AsyncImage(url: url) { phase in
                                    if let image = phase.image { image.resizable().scaledToFill() } else { DS.placeholder }
                                }
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: DS.thumbCorner, style: .continuous))
                            }
                        }
                    }
                    .accessibilityIdentifier("wish-extra-images")
                }
                PhotosPicker(selection: $photoPick, matching: .images) {
                    Label(wish.imageName == nil ? "Добавить фото" : "Заменить фото", systemImage: "photo")
                }
            }

            Section {
                TextField("Название", text: Binding(get: { wish.title }, set: { wish.title = $0; wish.markEdited(.title) }), axis: .vertical)
                    .lineLimit(1...3)
                    .focused($titleFocused)
                    .accessibilityIdentifier("wish-title")
                if let full = wish.fullTitle, !full.isEmpty, full != wish.title {
                    Text(full)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("wish-full-title")
                }
                TextField("Цена", text: Binding(get: { wish.priceText }, set: { wish.priceText = $0; wish.markEdited(.price) }))
                    .accessibilityIdentifier("wish-price")
                TextField("Размер, цвет", text: $wish.details)
                    .accessibilityIdentifier("wish-details")
            }

            shopDetails(wish)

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
        .scrollContentBackground(theme == .neutral ? .automatic : .hidden)
        .collectionTheme(theme, showsMotif: false, grouped: true)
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
                current.markEdited(.image)
                model.library.save()
                photoPick = nil
            }
        }
    }

    /// What the shop states: brand, shop, variant, stock, the price before a discount, and when the price was read.
    @ViewBuilder
    private func shopDetails(_ wish: WishItem) -> some View {
        let hasLink = wish.url?.scheme?.hasPrefix("http") == true
        let rows: [(LocalizedStringKey, String)] = [
            wish.brand.map { ("Бренд", $0) },
            wish.storeName.map { ("Магазин", $0) },
            wish.variantText.map { ("Вариант", $0) },
            availabilityText(wish.availability).map { ("Наличие", $0) },
        ].compactMap { $0 }
        if !rows.isEmpty || wish.regularPriceText != nil || wish.priceUpdatedAt != nil || hasLink {
            Section {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    LabeledContent(row.0, value: row.1)
                }
                if let regular = wish.regularPriceText, !wish.priceText.isEmpty {
                    LabeledContent("Без скидки") {
                        Text(regular).strikethrough().foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("wish-regular-price")
                }
                if hasLink {
                    Button { refreshPrice(wish) } label: {
                        if isRefreshingPrice { ProgressView() } else { Label("Обновить цену", systemImage: "arrow.clockwise") }
                    }
                    .disabled(isRefreshingPrice)
                    .accessibilityIdentifier("wish-refresh-price")
                }
            } header: {
                Text("Из магазина")
            } footer: {
                if let at = wish.priceUpdatedAt {
                    Text("Цена от \(at.formatted(date: .abbreviated, time: .shortened)). Duo не следит за ценой сам — только по кнопке.")
                }
            }
        }
    }

    private func availabilityText(_ a: Availability) -> String? {
        switch a {
        case .inStock: return String(localized: "Есть в наличии")
        case .outOfStock: return String(localized: "Нет в наличии")
        case .preorder: return String(localized: "Предзаказ")
        default: return nil
        }
    }

    /// An explicit request: the shop's current price replaces the stored one, also one typed by hand.
    private func refreshPrice(_ wish: WishItem) {
        let id = wish.id
        commit(id: id)
        isRefreshingPrice = true
        Task {
            if let w = model.library.wish(id: id) {
                var edited = w.edited
                edited.remove(.price)
                w.editedFieldsRaw = edited.stored
            }
            let outcome = await model.library.refreshPrice(id: id)
            isRefreshingPrice = false
            switch outcome {
            case .updated: model.show(notice: String(localized: "Цена обновлена")); Haptics.success()
            case .unchanged: model.show(notice: String(localized: "Цена не изменилась"))
            case .notFound: model.show(notice: String(localized: "Магазин не показал цену"))
            case .offline: model.show(notice: String(localized: "Нет подключения"))
            case .editedByHand: break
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
