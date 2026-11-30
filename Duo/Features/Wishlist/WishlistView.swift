import SwiftUI
import SwiftData
import PhotosUI
import DuoCore

struct WishlistView: View {
    @Binding var showSettings: Bool
    /// Re-renders the owner labels when the partner's name is changed in Settings.
    @AppStorage("partnerName") private var partnerName = ""
    /// The tab decides the atmosphere: her list is romantic, mine is calm, ours is warm.
    private var theme: CollectionTheme { owner.theme }

    @Environment(AppModel.self) private var model
    @Query(sort: \WishItem.createdAt, order: .reverse) private var wishes: [WishItem]
    @State private var owner: WishOwner = Prefs.lastWishOwner
    /// nil = every status.
    @State private var status: WishStatus?
    @State private var search = ""
    @State private var path: [String] = []
    @State private var showExport = false
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var photoPick: PhotosPickerItem?

    private var ownerWishes: [WishItem] { wishes.filter { $0.ownerRaw == owner.rawValue } }

    private var visible: [WishItem] {
        ownerWishes
            .filter { wish in
                if let status, wish.statusRaw != status.rawValue { return false }
                return search.isEmpty || SearchMatcher.matches(query: search, in: wish.searchFields)
            }
            .sorted { a, b in
                // Still wanted first, then by priority, newest first.
                let aw = a.status == .wanted, bw = b.status == .wanted
                if aw != bw { return aw }
                if a.priority != b.priority { return a.priority > b.priority }
                return a.createdAt > b.createdAt
            }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    Picker("Чьё желание", selection: $owner) {
                        ForEach(WishOwner.allCases) { o in Text(o.title).tag(o) }
                    }
                    .pickerStyle(.segmented)
                    .id(partnerName)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 8, leading: DS.pagePadding, bottom: 0, trailing: DS.pagePadding))
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("wish-owner")

                    ChipRow {
                        Chip(title: String(localized: "Все"), isSelected: status == nil) { status = nil }
                        ForEach(WishStatus.allCases) { s in
                            Chip(title: s.title, symbol: s.symbol, isSelected: status == s) { status = status == s ? nil : s }
                        }
                    }
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                let items = visible
                if items.isEmpty {
                    emptyState
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(items) { wish in
                        WishListItem(wish: wish, delete: { model.library.delete(wish) }, setStatus: { set($0, for: wish) })
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(theme == .neutral ? .automatic : .hidden)
            .collectionTheme(theme)
            .searchable(text: $search, prompt: Text("Поиск"))
            .navigationTitle("Wishlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton(showSettings: $showSettings) }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showExport = true } label: { Image(systemName: "square.and.arrow.up") }
                        .disabled(ownerWishes.isEmpty)
                        .accessibilityLabel(Text("Поделиться списком"))
                        .accessibilityIdentifier("wish-export")
                    Menu {
                        Button {
                            model.incomingLink = nil
                            model.showQuickAdd = true
                        } label: { Label("Ссылка или название", systemImage: "link") }
                        Button { showPhotoPicker = true } label: { Label("Из фото", systemImage: "photo") }
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button { showCamera = true } label: { Label("Снять на камеру", systemImage: "camera") }
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Text("Добавить"))
                    .accessibilityIdentifier("wish-add")
                }
            }
            .navigationDestination(for: String.self) { id in
                WishEditView(wishID: id, theme: theme)
            }
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoPick, matching: .images)
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    if let data = image.jpegData(compressionQuality: 0.9) { Task { await addWish(fromPhoto: data) } }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showExport) {
                WishExportView(owner: owner, wishes: ownerWishes)
            }
            .onChange(of: photoPick) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) { await addWish(fromPhoto: data) }
                    photoPick = nil
                }
            }
            .onChange(of: owner) { _, new in Prefs.lastWishOwner = new }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(wishes.isEmpty ? "Здесь будут желания" : "Ничего не найдено", systemImage: "gift")
        } description: {
            Text(wishes.isEmpty ? "Добавьте желание ссылкой из магазина, фотографией или просто названием." : "В этом списке пока нет подходящих желаний.")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private func set(_ status: WishStatus, for wish: WishItem) {
        wish.statusRaw = status.rawValue
        model.library.save()
        Haptics.light()
    }

    /// Photo first, name second: the wish is created at once and opened so the title can be typed.
    private func addWish(fromPhoto data: Data) async {
        guard let name = await model.library.importImage(data) else { return }
        let wish = model.library.addWish(title: "", owner: owner)
        wish.imageName = name
        model.library.save()
        path = [wish.id]
    }
}

/// One list entry with its swipe actions. A separate view keeps the list's type small, so the first render of the
/// Wishlist stays quick.
struct WishListItem: View {
    let wish: WishItem
    let delete: () -> Void
    let setStatus: (WishStatus) -> Void

    var body: some View {
        NavigationLink(value: wish.id) {
            WishRow(wish: wish)
        }
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing) {
            Button(role: .destructive, action: delete) { Label("Удалить", systemImage: "trash") }
        }
        .swipeActions(edge: .leading) {
            if wish.status == .wanted {
                Button { setStatus(.bought) } label: { Label("Куплено", systemImage: "bag") }.tint(DS.accent)
                Button { setStatus(.gifted) } label: { Label("Подарено", systemImage: "gift") }.tint(.green)
            } else {
                Button { setStatus(.wanted) } label: { Label("Хочет", systemImage: "heart") }.tint(.gray)
            }
        }
    }
}

/// List row: a large photo, the short title and the price. Everything else lives on the detail screen.
struct WishRow: View {
    let wish: WishItem

    var body: some View {
        HStack(spacing: 14) {
            ThumbImage(name: wish.imageName, size: 84, symbol: "gift")
            VStack(alignment: .leading, spacing: 5) {
                Text(wish.title.isEmpty ? String(localized: "Без названия") : wish.title)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if !wish.priceText.isEmpty {
                    Text(wish.priceText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .accessibilityIdentifier("wish-row-price")
                }
            }
            Spacer(minLength: 0)
            if wish.status != .wanted {
                Image(systemName: wish.status.symbol)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(Text(wish.status.title))
            }
        }
        .padding(.vertical, 4)
        .opacity(wish.status == .wanted ? 1 : 0.55)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("wish-row")
        .onAppear { PerfProbe.wishRowAppeared() }
    }
}

/// System camera for "photograph the thing in the shop".
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onImage(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
