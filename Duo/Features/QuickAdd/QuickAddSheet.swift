import SwiftUI
import UIKit
import DuoCore

/// One sheet for everything: paste a link or type a name, the section is suggested, one tap saves.
struct QuickAddSheet: View {
    /// Re-renders the owner labels when the partner's name is changed in Settings.
    @AppStorage("partnerName") private var partnerName = ""
    let currentSection: AppSection
    let onSaved: (SaveResult) -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var section: AppSection = .trends
    /// Once the user picks a section by hand, suggestions stop overriding the choice.
    @State private var sectionChosenByUser = false
    @State private var owner: WishOwner = Prefs.lastWishOwner
    @State private var duplicate: SaveResult?
    @FocusState private var fieldFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var link: ClassifiedLink? { LinkClassifier.firstURL(in: text).map { LinkClassifier.classify($0) } }
    private var canSave: Bool { !trimmed.isEmpty && !(link == nil && section == .trends) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    inputField
                    if trimmed.isEmpty {
                        PasteButton(payloadType: String.self) { strings in
                            text = strings.first ?? ""
                        }
                        .labelStyle(.titleAndIcon)
                        .buttonBorderShape(.capsule)
                        .tint(DS.accent)
                        .accessibilityIdentifier("quickadd-paste")
                    }
                    if let link { detectedRow(link) }
                    if !trimmed.isEmpty { destination }
                    if let duplicate { duplicateRow(duplicate) }
                }
                .padding(DS.pagePadding)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Добавить")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { saveButton }
        }
        .onAppear(perform: start)
        .onChange(of: text) { _, _ in
            duplicate = nil
            suggestSection()
        }
    }

    private var inputField: some View {
        HStack(alignment: .top, spacing: 8) {
            TextField("Ссылка или название", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .textInputAutocapitalization(.sentences)
                .autocorrectionDisabled()
                .focused($fieldFocused)
                .submitLabel(.done)
                .accessibilityIdentifier("quickadd-field")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Очистить"))
            }
        }
        .padding(14)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func detectedRow(_ link: ClassifiedLink) -> some View {
        HStack(spacing: 8) {
            Image(systemName: link.platform.symbol).foregroundStyle(DS.accent)
            Text(link.platform == .web ? LinkClassifier.normalizedHost(link.url.host ?? "") : link.platform.displayName)
                .font(.subheadline.weight(.medium))
            Spacer()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickadd-detected")
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Раздел", selection: Binding(get: { section }, set: { section = $0; sectionChosenByUser = true })) {
                ForEach(AppSection.allCases) { s in
                    Text(s.title).tag(s)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("quickadd-section")

            if section == .wishlist {
                Picker("Чьё желание", selection: $owner) {
                    ForEach(WishOwner.allCases) { o in Text(o.title).tag(o) }
                }
                .pickerStyle(.segmented)
                .id(partnerName)
            }
            if link == nil && section == .trends {
                Text("Тренд сохраняется по ссылке на видео. Для названия без ссылки выберите Wishlist или Идеи.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func duplicateRow(_ result: SaveResult) -> some View {
        HStack {
            Label("Уже сохранено", systemImage: "checkmark.circle")
                .font(.subheadline.weight(.medium))
            Spacer()
            Button("Показать") {
                onSaved(result)
                dismiss()
            }
            .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(DS.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("quickadd-duplicate")
    }

    private var saveButton: some View {
        Button(action: save) {
            Text("Сохранить")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .disabled(!canSave)
        .padding(.horizontal, DS.pagePadding)
        .padding(.vertical, 10)
        .background(.bar)
        .accessibilityIdentifier("quickadd-save")
    }

    // MARK: Behaviour

    private func start() {
        section = currentSection
        if let incoming = model.incomingLink, !incoming.isEmpty {
            text = incoming
            model.incomingLink = nil
            suggestSection()
        } else {
            fieldFocused = true
        }
    }

    private func suggestSection() {
        guard !sectionChosenByUser else { return }
        if let link {
            section = AppSection(SectionSuggester.suggest(for: link))
        } else if !trimmed.isEmpty {
            // A plain name cannot be a trend; stay in the current section when that makes sense.
            section = currentSection == .wishlist ? .wishlist : .ideas
        }
    }

    private func save() {
        guard canSave else { return }
        if let link {
            let result = model.library.saveLink(link.url, to: section, owner: owner)
            if result.isDuplicate {
                duplicate = result
                Haptics.warning()
                return
            }
            finish(result)
        } else {
            switch section {
            case .wishlist:
                let item = model.library.addWish(title: trimmed, owner: owner)
                finish(SaveResult(section: .wishlist, itemID: item.id, isDuplicate: false))
            case .ideas, .trends:
                let item = model.library.addIdea(title: trimmed)
                finish(SaveResult(section: .ideas, itemID: item.id, isDuplicate: false))
            }
        }
    }

    private func finish(_ result: SaveResult) {
        if result.section == .wishlist { Prefs.lastWishOwner = owner }
        Haptics.success()
        onSaved(result)
        dismiss()
    }
}
