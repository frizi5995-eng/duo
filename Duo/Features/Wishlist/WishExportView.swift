import SwiftUI
import PDFKit
import DuoCore

/// Choose wishes → choose a format → see exactly what will be sent → share through the system sheet.
struct WishExportView: View {
    let owner: WishOwner
    let wishes: [WishItem]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String> = []
    @State private var format: WishExportFormat = .image
    @State private var preview = ExportPreview()

    /// The generated export, rebuilt whenever the selection or the format changes.
    struct ExportPreview {
        var image: UIImage?
        var pdfURL: URL?
        var pdfData: Data?
        var text: String = ""
    }

    private var chosen: [WishItem] { wishes.filter { selected.contains($0.id) } }
    private var heading: String { owner.exportHeading }
    private var generationKey: String { format.rawValue + "|" + chosen.map { $0.id }.joined(separator: ",") }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Формат", selection: $format) {
                        ForEach(WishExportFormat.allCases) { f in Text(f.title).tag(f) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("export-format")

                    BlockTitle(title: "Предпросмотр")
                    previewArea
                        .frame(maxWidth: .infinity)
                        .frame(height: 330)
                        .background(DS.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityIdentifier("export-preview")

                    HStack {
                        BlockTitle(title: "Что отправить")
                        Button(selected.count == wishes.count ? "Снять все" : "Выбрать все") {
                            selected = selected.count == wishes.count ? [] : Set(wishes.map { $0.id })
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    VStack(spacing: 0) {
                        ForEach(wishes) { wish in
                            Button { toggle(wish.id) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selected.contains(wish.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.title3)
                                        .foregroundStyle(selected.contains(wish.id) ? DS.accent : Color.secondary)
                                    ThumbImage(name: wish.imageName, size: 40, symbol: "gift")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(wish.title.isEmpty ? String(localized: "Без названия") : wish.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if !wish.priceText.isEmpty {
                                            Text(wish.priceText).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("export-item")
                        }
                    }
                    Text("Личные заметки, статусы покупки и приоритеты в экспорт не попадают.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(DS.pagePadding)
            }
            .navigationTitle("Поделиться списком")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) { shareBar }
            .task(id: generationKey) { generate() }
            .onAppear {
                if selected.isEmpty {
                    // By default share what is still wanted — bought and gifted things are not a wishlist any more.
                    let wanted = wishes.filter { $0.status == .wanted }
                    selected = Set((wanted.isEmpty ? wishes : wanted).map { $0.id })
                }
            }
        }
    }

    @ViewBuilder
    private var previewArea: some View {
        if chosen.isEmpty {
            ContentUnavailableView("Ничего не выбрано", systemImage: "checklist")
        } else {
            switch format {
            case .image:
                if let image = preview.image {
                    ScrollView { Image(uiImage: image).resizable().scaledToFit() }
                } else {
                    ProgressView()
                }
            case .pdf:
                if let data = preview.pdfData {
                    PDFPreview(data: data)
                } else {
                    ProgressView()
                }
            case .text:
                ScrollView {
                    Text(preview.text)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
        }
    }

    @ViewBuilder
    private var shareBar: some View {
        Group {
            switch format {
            case .image:
                if let image = preview.image, !chosen.isEmpty {
                    ShareLink(item: Image(uiImage: image), preview: SharePreview(heading, image: Image(uiImage: image))) { shareLabel }
                } else { disabledShare }
            case .pdf:
                if let url = preview.pdfURL, !chosen.isEmpty {
                    ShareLink(item: url, preview: SharePreview(heading)) { shareLabel }
                } else { disabledShare }
            case .text:
                if !preview.text.isEmpty, !chosen.isEmpty {
                    ShareLink(item: preview.text, preview: SharePreview(heading)) { shareLabel }
                } else { disabledShare }
            }
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .padding(.horizontal, DS.pagePadding)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var shareLabel: some View {
        Label("Поделиться", systemImage: "square.and.arrow.up")
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .accessibilityIdentifier("export-share")
    }

    private var disabledShare: some View {
        Button {} label: { shareLabel }.disabled(true)
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        Haptics.light()
    }

    private func generate() {
        let rows = WishlistExporter.rows(for: chosen, media: model.media)
        var next = ExportPreview()
        guard !rows.isEmpty else { preview = next; return }
        switch format {
        case .image:
            next.image = WishlistExporter.image(heading: heading, rows: rows)
        case .pdf:
            let data = WishlistExporter.pdf(heading: heading, rows: rows)
            next.pdfData = data
            next.pdfURL = WishlistExporter.writeTemporary(data, name: "Wishlist.pdf")
        case .text:
            next.text = WishlistExporter.text(heading: heading, rows: rows)
        }
        preview = next
    }
}

/// Real PDF preview (PDFKit), so links and pagination look exactly as the recipient will see them.
struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        view.document = PDFDocument(data: data)
    }
}
